package com.heshanj.mudal

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import java.util.Locale

data class TxAlert(
    val id: Long,
    val direction: String,
    val amountMinor: Long,
    val categoryName: String,
)

object NotificationHelper {
    const val CHANNEL_ID = "tx_alerts"
    private const val CHANNEL_NAME = "Transaction alerts"
    const val EXTRA_OPEN_TAB = "open_tab"
    const val TAB_ACTIVITY = "activity"
    private const val SUMMARY_NOTIFICATION_ID = Int.MAX_VALUE - 1
    private const val SUMMARY_REQUEST_CODE = 8999

    fun ensureChannel(context: Context) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                CHANNEL_NAME,
                NotificationManager.IMPORTANCE_DEFAULT,
            )
            manager.createNotificationChannel(channel)
        }
    }

    fun isChannelBlocked(context: Context): Boolean {
        ensureChannel(context)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        return manager.getNotificationChannel(CHANNEL_ID)?.importance ==
            NotificationManager.IMPORTANCE_NONE
    }

    fun hasEffectivePermission(context: Context): Boolean {
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) {
            return false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) {
                return false
            }
        }
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = manager.getNotificationChannel(CHANNEL_ID)
        return channel == null || channel.importance != NotificationManager.IMPORTANCE_NONE
    }

    fun postTransactionNotifications(context: Context, txs: List<TxAlert>) {
        if (txs.isEmpty() || !hasEffectivePermission(context)) {
            return
        }
        ensureChannel(context)
        val nm = NotificationManagerCompat.from(context)

        val toPostIndividual = if (txs.size > 3) txs.takeLast(2) else txs
        for (tx in toPostIndividual) {
            val notificationId = ((tx.id % (Int.MAX_VALUE - 2L)).toInt()).coerceAtLeast(1)
            val title = formatTitle(tx)
            val body = tx.categoryName.ifBlank { "Uncategorized" }
            val notification = buildNotification(
                context = context,
                requestCode = notificationId,
                title = title,
                body = body,
            )
            try {
                nm.notify(notificationId, notification)
            } catch (_: SecurityException) {
                return
            }
        }

        if (txs.size > 3) {
            val summary = buildNotification(
                context = context,
                requestCode = SUMMARY_REQUEST_CODE,
                title = "${txs.size} new transactions",
                body = "Tap to view in Activity",
            )
            try {
                nm.notify(SUMMARY_NOTIFICATION_ID, summary)
            } catch (_: SecurityException) {
                return
            }
        }
    }

    private fun formatTitle(tx: TxAlert): String {
        val amount = WidgetSnapshotStore.formatLkr(tx.amountMinor)
        return when (tx.direction.lowercase(Locale.ROOT)) {
            "expense" -> "-$amount"
            "income" -> "+$amount"
            "transfer" -> "Transfer · $amount"
            else -> amount
        }
    }

    private fun buildNotification(
        context: Context,
        requestCode: Int,
        title: String,
        body: String,
    ): Notification {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_OPEN_TAB, TAB_ACTIVITY)
        }
        val pendingIntent = PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val publicFallback = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_mudal)
            .setContentTitle("New transaction")
            .setAutoCancel(true)
            .build()

        return NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_mudal)
            .setContentTitle(title)
            .setContentText(body)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(publicFallback)
            .setContentIntent(pendingIntent)
            .setAutoCancel(true)
            .build()
    }
}
