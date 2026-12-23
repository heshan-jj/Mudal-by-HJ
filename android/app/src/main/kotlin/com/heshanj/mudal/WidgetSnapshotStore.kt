package com.heshanj.mudal

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import org.json.JSONArray
import org.json.JSONObject
import java.text.NumberFormat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.math.abs
import kotlin.math.roundToInt

/** Lightweight non-sensitive widget summary persisted across app restarts. */
object WidgetSnapshotStore {
    private const val PREFS_NAME = "mudal_widget_snapshot"
    private const val KEY_TODAY_SPENT_MINOR = "today_spent_minor"
    private const val KEY_TODAY_DATE_SLST = "today_date_slst"
    private const val KEY_GOALS_JSON = "goals_json"
    private val SLST_TZ: TimeZone = TimeZone.getTimeZone("Asia/Colombo")

    data class GoalItem(
        val name: String,
        val currentMinor: Long,
        val targetMinor: Long,
        val percent: Int,
    )

    fun currentSlstDate(): String {
        val fmt = SimpleDateFormat("yyyy-MM-dd", Locale.US)
        fmt.timeZone = SLST_TZ
        return fmt.format(Date())
    }

    fun saveAndNotify(
        context: Context,
        todaySpentMinor: Long,
        todayDateSlst: String,
        goals: List<Map<String, Any?>>,
    ) {
        val goalsArr = JSONArray()
        for (goal in goals.take(3)) {
            val name = (goal["name"] as? String)?.trim().orEmpty()
            if (name.isEmpty()) continue
            val currentMinor = (goal["currentMinor"] as? Number)?.toLong() ?: 0L
            val targetMinor = (goal["targetMinor"] as? Number)?.toLong() ?: 0L
            val pctRaw = (goal["percent"] as? Number)?.toDouble()
                ?: if (targetMinor > 0L) (currentMinor * 100.0 / targetMinor) else 0.0
            val pct = pctRaw.roundToInt().coerceIn(0, 100)
            goalsArr.put(
                JSONObject()
                    .put("name", name)
                    .put("currentMinor", currentMinor)
                    .put("targetMinor", targetMinor)
                    .put("percent", pct),
            )
        }

        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putLong(KEY_TODAY_SPENT_MINOR, todaySpentMinor.coerceAtLeast(0L))
            .putString(KEY_TODAY_DATE_SLST, todayDateSlst)
            .putString(KEY_GOALS_JSON, goalsArr.toString())
            .apply()

        notifyAllWidgets(context)
    }

    fun readTodaySpentMinor(context: Context): Long {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val storedDate = prefs.getString(KEY_TODAY_DATE_SLST, null)
        // Automatically reset to 0 once SLST midnight passes, even before the app opens.
        if (storedDate != currentSlstDate()) {
            return 0L
        }
        return prefs.getLong(KEY_TODAY_SPENT_MINOR, 0L).coerceAtLeast(0L)
    }

    fun readGoals(context: Context): List<GoalItem> {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_GOALS_JSON, null) ?: return emptyList()
        return try {
            val arr = JSONArray(raw)
            buildList {
                for (i in 0 until arr.length()) {
                    val obj = arr.optJSONObject(i) ?: continue
                    val name = obj.optString("name", "").trim()
                    if (name.isEmpty()) continue
                    add(
                        GoalItem(
                            name = name,
                            currentMinor = obj.optLong("currentMinor", 0L).coerceAtLeast(0L),
                            targetMinor = obj.optLong("targetMinor", 0L).coerceAtLeast(0L),
                            percent = obj.optInt("percent", 0).coerceIn(0, 100),
                        ),
                    )
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun formatLkr(minor: Long): String {
        val safe = abs(minor)
        val major = safe / 100L
        val cents = (safe % 100L).toInt()
        val nf = NumberFormat.getIntegerInstance(Locale.US)
        val centsStr = cents.toString().padStart(2, '0')
        return "Rs. ${nf.format(major)}.$centsStr"
    }

    fun formatCompactLkr(minor: Long): String {
        val major = abs(minor) / 100.0
        return when {
            major >= 1_000_000 -> formatCompactUnit(major / 1_000_000.0, "M")
            major >= 1_000 -> formatCompactUnit(major / 1_000.0, "k")
            else -> {
                val nf = NumberFormat.getIntegerInstance(Locale.US)
                nf.format(major.toLong())
            }
        }
    }

    private fun formatCompactUnit(value: Double, suffix: String): String {
        val rounded = (value * 10.0).roundToInt() / 10.0
        return if (rounded % 1.0 == 0.0) {
            "${rounded.toInt()}$suffix"
        } else {
            String.format(Locale.US, "%.1f%s", rounded, suffix)
        }
    }

    fun launchAppIntent(context: Context, requestCode: Int): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    fun notifyAllWidgets(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        val todayIds = manager.getAppWidgetIds(
            ComponentName(context, TodaySpentWidgetProvider::class.java),
        )
        if (todayIds.isNotEmpty()) {
            TodaySpentWidgetProvider.updateWidgets(context, manager, todayIds)
        }

        val goalIds = manager.getAppWidgetIds(
            ComponentName(context, GoalsWidgetProvider::class.java),
        )
        if (goalIds.isNotEmpty()) {
            GoalsWidgetProvider.updateWidgets(context, manager, goalIds)
        }
    }
}
