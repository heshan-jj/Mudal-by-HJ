package com.heshanj.mudal

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.widget.RemoteViews

/** Home-screen widget displaying today's SLST LKR spending total. */
class TodaySpentWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        updateWidgets(context, appWidgetManager, appWidgetIds)
    }

    companion object {
        fun updateWidgets(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetIds: IntArray,
        ) {
            val todayMinor = WidgetSnapshotStore.readTodaySpentMinor(context)
            val amountText = WidgetSnapshotStore.formatLkr(todayMinor)
            val launchPending = WidgetSnapshotStore.launchAppIntent(context, requestCode = 101)

            for (appWidgetId in appWidgetIds) {
                val views = RemoteViews(context.packageName, R.layout.widget_today_spent).apply {
                    setTextViewText(R.id.widget_today_amount, amountText)
                    setOnClickPendingIntent(R.id.widget_today_root, launchPending)
                }
                appWidgetManager.updateAppWidget(appWidgetId, views)
            }
        }
    }
}
