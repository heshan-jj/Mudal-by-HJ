package com.heshanj.moneyyyy

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.provider.Telephony
import androidx.core.content.ContextCompat

object SmsReader {
    val REQUIRED_PERMISSIONS = arrayOf(
        Manifest.permission.READ_SMS,
        Manifest.permission.RECEIVE_SMS,
    )

    fun hasPermissions(context: Context): Boolean = REQUIRED_PERMISSIONS.all { permission ->
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED
    }

    fun readInboxSms(context: Context, sinceMs: Long): List<Map<String, Any>> {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.READ_SMS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            throw SecurityException("READ_SMS permission not granted")
        }

        val projection = arrayOf(
            Telephony.Sms.Inbox.ADDRESS,
            Telephony.Sms.Inbox.BODY,
            Telephony.Sms.Inbox.DATE,
        )
        val selection = if (sinceMs > 0L) "${Telephony.Sms.Inbox.DATE} >= ?" else null
        val selectionArgs = if (sinceMs > 0L) arrayOf(sinceMs.toString()) else null
        val sortOrder = "${Telephony.Sms.Inbox.DATE} ASC"

        val results = ArrayList<Map<String, Any>>()
        context.contentResolver.query(
            Telephony.Sms.Inbox.CONTENT_URI,
            projection,
            selection,
            selectionArgs,
            sortOrder,
        )?.use { cursor ->
            val senderIdx = cursor.getColumnIndexOrThrow(Telephony.Sms.Inbox.ADDRESS)
            val bodyIdx = cursor.getColumnIndexOrThrow(Telephony.Sms.Inbox.BODY)
            val dateIdx = cursor.getColumnIndexOrThrow(Telephony.Sms.Inbox.DATE)

            while (cursor.moveToNext()) {
                val sender = cursor.getString(senderIdx) ?: continue
                val body = cursor.getString(bodyIdx) ?: continue
                val receivedAtMs = cursor.getLong(dateIdx)
                results.add(
                    mapOf(
                        "sender" to sender,
                        "body" to body,
                        "receivedAtMs" to receivedAtMs,
                    ),
                )
            }
        }
        return results
    }
}
