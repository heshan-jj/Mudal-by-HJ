package com.heshanj.mudal

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.view.View
import android.widget.RemoteViews

/** Home-screen widget showing progress toward up to 3 active savings goals. */
class GoalsWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        updateWidgets(context, appWidgetManager, appWidgetIds)
    }

    companion object {
        private val ROW_IDS = intArrayOf(
            R.id.widget_goal_row_1,
            R.id.widget_goal_row_2,
            R.id.widget_goal_row_3,
        )
        private val NAME_IDS = intArrayOf(
            R.id.widget_goal_name_1,
            R.id.widget_goal_name_2,
            R.id.widget_goal_name_3,
        )
        private val AMOUNT_IDS = intArrayOf(
            R.id.widget_goal_amount_1,
            R.id.widget_goal_amount_2,
            R.id.widget_goal_amount_3,
        )
        private val PROGRESS_IDS = intArrayOf(
            R.id.widget_goal_progress_1,
            R.id.widget_goal_progress_2,
            R.id.widget_goal_progress_3,
        )
        private val PCT_IDS = intArrayOf(
            R.id.widget_goal_pct_1,
            R.id.widget_goal_pct_2,
            R.id.widget_goal_pct_3,
        )

        fun updateWidgets(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetIds: IntArray,
        ) {
            val goals = WidgetSnapshotStore.readGoals(context)
            val launchPending = WidgetSnapshotStore.launchAppIntent(context, requestCode = 102)

            for (appWidgetId in appWidgetIds) {
                val views = RemoteViews(context.packageName, R.layout.widget_goals).apply {
                    setOnClickPendingIntent(R.id.widget_goals_root, launchPending)
                    if (goals.isEmpty()) {
                        setViewVisibility(R.id.widget_goals_empty, View.VISIBLE)
                        for (rowId in ROW_IDS) {
                            setViewVisibility(rowId, View.GONE)
                        }
                    } else {
                        setViewVisibility(R.id.widget_goals_empty, View.GONE)
                        for (i in ROW_IDS.indices) {
                            if (i < goals.size) {
                                val goal = goals[i]
                                val cur = WidgetSnapshotStore.formatCompactLkr(goal.currentMinor)
                                val tgt = WidgetSnapshotStore.formatCompactLkr(goal.targetMinor)
                                setViewVisibility(ROW_IDS[i], View.VISIBLE)
                                setTextViewText(NAME_IDS[i], goal.name)
                                setTextViewText(AMOUNT_IDS[i], "Rs. $cur / $tgt")
                                setProgressBar(PROGRESS_IDS[i], 100, goal.percent, false)
                                setTextViewText(PCT_IDS[i], "${goal.percent}%")
                            } else {
                                setViewVisibility(ROW_IDS[i], View.GONE)
                            }
                        }
                    }
                }
                appWidgetManager.updateAppWidget(appWidgetId, views)
            }
        }
    }
}
