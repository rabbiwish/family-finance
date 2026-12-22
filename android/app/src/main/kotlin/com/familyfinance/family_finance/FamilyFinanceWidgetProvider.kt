package com.familyfinance.family_finance

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * Home-screen widget: today's spending and cash in hand, plus a "+ খরচ"
 * button that opens quick entry. The app writes the texts through the
 * home_widget plugin (keys below) whenever its data changes.
 */
class FamilyFinanceWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.family_widget).apply {
                setTextViewText(R.id.widget_today_label, widgetData.getString("today_label", "আজকের খরচ"))
                setTextViewText(R.id.widget_today_value, widgetData.getString("today_value", "—"))
                setTextViewText(R.id.widget_cash_label, widgetData.getString("cash_label", "হাতের টাকা"))
                setTextViewText(R.id.widget_cash_value, widgetData.getString("cash_value", "—"))
                setTextViewText(R.id.widget_add_button, widgetData.getString("add_label", "+ খরচ"))
                setTextViewText(R.id.widget_updated, widgetData.getString("updated", ""))

                val open = HomeWidgetLaunchIntent.getActivity(
                    context, MainActivity::class.java, Uri.parse("familyfinance://home"))
                setOnClickPendingIntent(R.id.widget_root, open)

                val add = HomeWidgetLaunchIntent.getActivity(
                    context, MainActivity::class.java, Uri.parse("familyfinance://quick-entry"))
                setOnClickPendingIntent(R.id.widget_add_button, add)
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
