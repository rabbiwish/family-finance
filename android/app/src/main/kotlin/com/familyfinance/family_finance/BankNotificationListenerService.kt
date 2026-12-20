package com.familyfinance.family_finance

import android.app.Notification
import android.content.Context
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * 100% offline, privacy-first Android NotificationListenerService that captures
 * Bangladeshi Bank & MFS transaction notifications (bKash, Nagad, Rocket, Brac
 * Bank, Pubali Bank, UCB, City Bank, DBBL, EBL, etc.) into local SharedPreferences
 * for 1-tap review inside Family Finance. Never sends raw SMS to any server and
 * strictly ignores OTP/PIN/verification alerts.
 */
class BankNotificationListenerService : NotificationListenerService() {

    companion object {
        const val PREFS_NAME = "family_finance_bank_inbox"
        const val KEY_ITEMS = "pending_items_json"
        private const val MAX_ITEMS = 30

        private val KNOWN_FINANCE_PACKAGES = setOf(
            "com.bKash.customerapp",
            "com.konasl.nagad",
            "com.dbbl.mbs.apps.main",
            "com.dbbl.nexus.pay",
            "com.ucb.upay",
            "com.ucb.unet",
            "bd.com.ucb.unet",
            "com.bracbank.astha",
            "com.pubalibank.pibanking",
            "bd.com.pubalibank.pi",
            "com.thecitybank.citytouch",
            "com.ebl.skybanking",
            "com.ibbl.cellfin",
            "com.mtb.smartbanking",
            "com.primebank.myprime",
            "com.bankasia.smartapp",
            "com.trustbank.tap",
        )

        private val OTP_REGEX = Regex(
            """\b(otp|pin|verification\s*code|one[\s-]*time|secret\s*code|do\s*not\s*share|login\s*code|passcode)\b|ওটিপি|পিন|ভেরিফিকেশন""",
            RegexOption.IGNORE_CASE
        )

        private val BRAND_OR_TX_REGEX = Regex(
            """\b(bkash|nagad|rocket|upay|brac\s*bank|bbl|astha|pubali|pi\s*banking|ucb|unet|city\s*bank|citytouch|dbbl|nexus\s*pay|dutch[\s-]*bangla|ebl|skybanking|eastern\s*bank|islami\s*bank|ibbl|cellfin|mtb|scb|hsbc|cash\s*out|cash\s*in|send\s*money|payment|paid|debited|credited|spent|atm\s*withdraw|withdrawn|purchase|received|recharge|top[\s-]*up|transfer)\b|বিকাশ|নগদ|রকেট|ব্র্যাক|পূবালী|ইউসিবি|পেমেন্ট|রিচার্জ|ক্যাশ\s*আউট""",
            RegexOption.IGNORE_CASE
        )

        private val AMOUNT_REGEX = Regex(
            """(?:tk\.?|bdt|৳)\s*[0-9][0-9,]*(?:\.[0-9]{1,2})?|[0-9][0-9,]*(?:\.[0-9]{1,2})?\s*(?:tk\.?|bdt|taka|টাকা)""",
            RegexOption.IGNORE_CASE
        )

        fun detectSourceLabel(title: String, text: String, pkg: String): String {
            val combined = "$title $text $pkg".lowercase()
            return when {
                combined.contains("bkash") || combined.contains("বিকাশ") -> "bKash"
                combined.contains("nagad") || combined.contains("নগদ") -> "Nagad"
                combined.contains("rocket") || combined.contains("রকেট") -> "Rocket"
                combined.contains("upay") -> "Upay"
                combined.contains("astha") || combined.contains("brac") || combined.contains("bbl") || combined.contains("ব্র্যাক") -> "Brac Bank"
                combined.contains("pibanking") || combined.contains("pi banking") || combined.contains("pubali") || combined.contains("পূবালী") -> "Pubali PI Banking"
                combined.contains("ucb") || combined.contains("unet") || combined.contains("ইউসিবি") -> "UCB"
                combined.contains("citytouch") || combined.contains("city") -> "City Bank"
                combined.contains("nexus") || combined.contains("dbbl") || combined.contains("dutch") -> "DBBL"
                combined.contains("skybanking") || combined.contains("ebl") || combined.contains("eastern") -> "EBL"
                combined.contains("cellfin") || combined.contains("ibbl") || combined.contains("islami") -> "Islami Bank"
                title.isNotBlank() -> title.take(24)
                else -> "Bank / MFS"
            }
        }

        fun getPendingJson(context: Context): String {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            return prefs.getString(KEY_ITEMS, "[]") ?: "[]"
        }

        fun removeById(context: Context, id: String) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val arr = JSONArray(prefs.getString(KEY_ITEMS, "[]") ?: "[]")
            val next = JSONArray()
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                if (obj.optString("id") != id) {
                    next.put(obj)
                }
            }
            prefs.edit().putString(KEY_ITEMS, next.toString()).apply()
        }

        fun clearAll(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit().putString(KEY_ITEMS, "[]").apply()
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null || sbn.isOngoing) return
        val pkg = sbn.packageName ?: return
        if (pkg == applicationContext.packageName) return

        val extras = sbn.notification?.extras ?: return
        val title = (extras.getCharSequence(Notification.EXTRA_TITLE) ?: "").toString().trim()
        val bigText = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: "").toString().trim()
        val normalText = (extras.getCharSequence(Notification.EXTRA_TEXT) ?: "").toString().trim()
        val body = if (bigText.length >= normalText.length) bigText else normalText

        if (body.length < 10) return
        val combined = "$title $body"

        // Strictly ignore OTP / PIN / verification notifications.
        if (OTP_REGEX.containsMatchIn(combined)) return

        // Always require a currency amount.
        if (!AMOUNT_REGEX.containsMatchIn(combined)) return

        // Accept if from a known Bangladeshi banking/MFS app OR contains a financial keyword.
        val isKnownFinanceApp = KNOWN_FINANCE_PACKAGES.any { pkg.equals(it, ignoreCase = true) } ||
            pkg.contains("bkash", ignoreCase = true) ||
            pkg.contains("nagad", ignoreCase = true) ||
            pkg.contains("pubali", ignoreCase = true) ||
            pkg.contains("bracbank", ignoreCase = true) ||
            pkg.contains("ucb", ignoreCase = true) ||
            pkg.contains("citybank", ignoreCase = true) ||
            pkg.contains("dbbl", ignoreCase = true) ||
            pkg.contains("ebl", ignoreCase = true)
        if (!isKnownFinanceApp && !BRAND_OR_TX_REGEX.containsMatchIn(combined)) return

        val nowMs = System.currentTimeMillis()
        val source = detectSourceLabel(title, body, pkg)
        val fingerprint = "${source.lowercase()}|${body.trim().lowercase()}"

        val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val existing = JSONArray(prefs.getString(KEY_ITEMS, "[]") ?: "[]")

        // De-duplicate identical notification posted within the last 5 minutes.
        for (i in 0 until existing.length()) {
            val item = existing.optJSONObject(i) ?: continue
            val prevFp = item.optString("fingerprint")
            val prevTs = item.optLong("timestampMs", 0L)
            if (prevFp == fingerprint && (nowMs - prevTs) < 5 * 60 * 1000L) {
                return
            }
        }

        val entry = JSONObject().apply {
            put("id", UUID.randomUUID().toString())
            put("source", source)
            put("title", title)
            put("text", body)
            put("timestampMs", nowMs)
            put("fingerprint", fingerprint)
        }

        val updated = JSONArray()
        updated.put(entry)
        val limit = minOf(existing.length(), MAX_ITEMS - 1)
        for (i in 0 until limit) {
            updated.put(existing.get(i))
        }
        prefs.edit().putString(KEY_ITEMS, updated.toString()).apply()
    }
}
