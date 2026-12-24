package com.heshanj.mudal

import android.content.BroadcastReceiver
import android.content.Context
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

data class DrainResult(
    val skipped: Boolean,
    val parsed: Int = 0,
    val queuedUnparsed: Int = 0,
    val ignored: Int = 0,
    val duplicates: Int = 0,
) {
    fun toMap(): Map<String, Int> = mapOf(
        "parsed" to parsed,
        "queuedUnparsed" to queuedUnparsed,
        "ignored" to ignored,
        "duplicates" to duplicates,
    )
}

object SmsIngestCoordinator {
    private const val DB_FILENAME = "moneyyyy.db"

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var foregroundOwner: WeakReference<Any>? = null

    @Volatile
    private var listenerOwner: WeakReference<Any>? = null

    @Volatile
    private var listenerRef: WeakReference<(() -> Unit)>? = null

    private val isForeground: Boolean
        get() = foregroundOwner?.get() != null

    fun setForeground(owner: Any, inForeground: Boolean) {
        if (inForeground) {
            foregroundOwner = WeakReference(owner)
        } else if (foregroundOwner?.get() === owner) {
            foregroundOwner = null
        }
    }

    fun setListener(owner: Any, listener: (() -> Unit)?) {
        if (listener == null) {
            if (listenerOwner?.get() === owner) {
                listenerOwner = null
                listenerRef = null
            }
        } else {
            listenerOwner = WeakReference(owner)
            listenerRef = WeakReference(listener)
        }
    }

    fun drainFromBroadcast(context: Context, pendingResult: BroadcastReceiver.PendingResult) {
        val appContext = context.applicationContext
        executor.execute {
            try {
                drain(appContext, allowNotifications = !isForeground, notifyUiListener = true)
            } catch (_: Throwable) {
                // Never crash the process from a background SMS broadcast; SMS stays queued.
            } finally {
                pendingResult.finish()
            }
        }
    }

    fun drainAsync(
        context: Context,
        allowNotifications: Boolean,
        callback: (DrainResult) -> Unit,
    ) {
        val appContext = context.applicationContext
        executor.execute {
            val result = try {
                drain(
                    appContext,
                    allowNotifications = allowNotifications,
                    notifyUiListener = false,
                )
            } catch (_: Throwable) {
                DrainResult(skipped = true)
            }
            mainHandler.post { callback(result) }
        }
    }

    fun drain(
        context: Context,
        allowNotifications: Boolean,
        notifyUiListener: Boolean = true,
    ): DrainResult {
        val dbFile = File(context.filesDir, DB_FILENAME)
        if (!dbFile.exists()) {
            return DrainResult(skipped = true)
        }

        val entries = SmsReceiver.peekQueuedEntries(context)
        if (entries.isEmpty()) {
            return DrainResult(skipped = false)
        }

        val batchArr = JSONArray()
        val drainedIds = HashSet<String>(entries.size)
        for (entry in entries) {
            drainedIds.add(entry.queueId)
            batchArr.put(
                JSONObject()
                    .put("sender", entry.sender)
                    .put("body", entry.body)
                    .put("received_at_ms", entry.receivedAtMs),
            )
        }

        val dbKey = SecureKeyStore.getOrCreateDbKey(context)
        val rawJson = NativeSmsBridge.ingestSmsBatchJson(
            dbPath = dbFile.absolutePath,
            dbKey = dbKey,
            batchJson = batchArr.toString(),
            nowMs = System.currentTimeMillis(),
        )
        val payload = JSONObject(rawJson)
        if (payload.has("error") || payload.optBoolean("skipped_not_onboarded", false)) {
            return DrainResult(skipped = true)
        }

        SmsReceiver.ackQueuedIds(context, drainedIds)

        val report = payload.optJSONObject("report")
        val parsed = report?.optInt("parsed", 0) ?: 0
        val queuedUnparsed = report?.optInt("queued_unparsed", 0) ?: 0
        val ignored = report?.optInt("ignored", 0) ?: 0
        val duplicates = report?.optInt("duplicates", 0) ?: 0

        val widgetJson = payload.optJSONObject("widget_snapshot")
        if (widgetJson != null) {
            val todaySpent = widgetJson.optLong("today_spent_minor", 0L)
            val todayDate = widgetJson.optString(
                "today_date_slst",
                WidgetSnapshotStore.currentSlstDate(),
            )
            val goalsArr = widgetJson.optJSONArray("goals") ?: JSONArray()
            val goals = buildList<Map<String, Any?>> {
                for (i in 0 until goalsArr.length()) {
                    val g = goalsArr.optJSONObject(i) ?: continue
                    add(
                        mapOf(
                            "name" to g.optString("name", ""),
                            "currentMinor" to g.optLong("current_minor", 0L),
                            "targetMinor" to g.optLong("target_minor", 0L),
                            "percent" to g.optDouble("percent", 0.0),
                        ),
                    )
                }
            }
            WidgetSnapshotStore.saveAndNotify(
                context = context,
                todaySpentMinor = todaySpent,
                todayDateSlst = todayDate,
                goals = goals,
            )
        }

        val txArr = payload.optJSONArray("transactions") ?: JSONArray()
        val alerts = buildList {
            for (i in 0 until txArr.length()) {
                val tx = txArr.optJSONObject(i) ?: continue
                add(
                    TxAlert(
                        id = tx.optLong("id", 0L),
                        direction = tx.optString("direction", "expense"),
                        amountMinor = tx.optLong("amount_minor", 0L),
                        categoryName = tx.optString("category_name", "Uncategorized"),
                    ),
                )
            }
        }

        val notificationsEnabled = payload.optBoolean("notifications_enabled", false)
        if (allowNotifications && notificationsEnabled && alerts.isNotEmpty()) {
            NotificationHelper.postTransactionNotifications(context, alerts)
        }

        if (notifyUiListener && (parsed > 0 || queuedUnparsed > 0 || alerts.isNotEmpty())) {
            val listener = listenerRef?.get()
            if (listener != null) {
                mainHandler.post { listener() }
            }
        }

        return DrainResult(
            skipped = false,
            parsed = parsed,
            queuedUnparsed = queuedUnparsed,
            ignored = ignored,
            duplicates = duplicates,
        )
    }
}
