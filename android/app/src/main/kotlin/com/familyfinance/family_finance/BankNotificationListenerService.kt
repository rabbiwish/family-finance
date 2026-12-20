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

        private val OTP_REGEX = Regex(
            """\b(otp|pin|verification\s*code|one[\s-]*time|secret\s*code|do\s*not\s*share|login\s*code)\b|ওটিপি|পিন|ভেরিফিকেশন""",
            RegexOption.IGNORE_CASE
        )

        private val BRAND_OR_TX_REGEX = Regex(
            """\b(bkash|nagad|rocket|upay|brac\s*bank|pubali|ucb|city\s*bank|dbbl|dutch[\s-]*bangla|ebl|eastern\s*bank|islami\s*bank|ibbl|mtb|scb|hsbc|cash\s*out|cash\s*in|send\s*money|payment\s*of|debited|credited|spent\s*bdt|spent\s*tk|atm\s*withdraw|pos\s*purchase|received\s*tk|received\s*bdt)\b|বিকাশ|নগদ|রকেট|ব্র্যাক|পূবালী|ইউসিবি""",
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
                combined.contains("brac") || combined.contains("ব্র্যাক") -> "Brac Bank"
                combined.contains("pubali") || combined.contains("পূবালী") -> "Pubali Bank"
                combined.contains("ucb") || combined.contains("ইউসিবি") -> "UCB"
                combined.contains("city") -> "City Bank"
                combined.contains("dbbl") || combined.contains("dutch") -> "DBBL"
                combined.contains("ebl") || combined.contains("eastern") -> "EBL"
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

        // Require BOTH a financial brand/tx keyword AND a currency amount.
        if (!BRAND_OR_TX_REGEX.containsMatchIn(combined)) return
        if (!AMOUNT_REGEX.containsMatchIn(combined)) return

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
