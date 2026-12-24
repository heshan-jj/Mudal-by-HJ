package com.heshanj.mudal

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.provider.Telephony
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

data class QueuedSmsEntry(
    val queueId: String,
    val sender: String,
    val body: String,
    val receivedAtMs: Long,
)

class SmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) {
            return
        }

        val parts = Telephony.Sms.Intents.getMessagesFromIntent(intent)
        if (parts.isNullOrEmpty()) {
            return
        }

        // Reassemble multi-part bank SMS PDUs from the same sender within one broadcast.
        val grouped = LinkedHashMap<String, Pair<StringBuilder, Long>>()
        for (msg in parts) {
            val sender = msg.displayOriginatingAddress ?: continue
            val bodyPart = msg.displayMessageBody ?: continue
            val ts = msg.timestampMillis
            val existing = grouped[sender]
            if (existing == null) {
                grouped[sender] = StringBuilder(bodyPart) to ts
            } else {
                existing.first.append(bodyPart)
            }
        }
        if (grouped.isEmpty()) {
            return
        }

        val incoming = grouped.map { (sender, pair) ->
            Triple(sender, pair.first.toString(), pair.second)
        }
        var enqueued = false
        try {
            enqueue(context.applicationContext, incoming)
            enqueued = true
        } catch (_: Exception) {
            // Never crash the broadcast receiver process or leak SMS content in logs.
        }
        if (enqueued) {
            val pendingResult = goAsync()
            SmsIngestCoordinator.drainFromBroadcast(context.applicationContext, pendingResult)
        }
    }

    companion object {
        private const val PREFS_NAME = "moneyyyy_sms_queue"
        private const val KEY_QUEUE_CT = "queue_ct"
        private const val KEY_QUEUE_IV = "queue_iv"
        private val lock = Any()

        private fun enqueue(context: Context, messages: List<Triple<String, String, Long>>) =
            synchronized(lock) {
                val arr = readQueueArrayLocked(context)
                for ((sender, body, ts) in messages) {
                    val obj = JSONObject()
                        .put("queueId", UUID.randomUUID().toString())
                        .put("sender", sender)
                        .put("body", body)
                        .put("receivedAtMs", ts)
                    arr.put(obj)
                }
                writeQueueArrayLocked(context, arr)
            }

        fun peekQueuedEntries(context: Context): List<QueuedSmsEntry> = synchronized(lock) {
            val arr = readQueueArrayLocked(context)
            var mutated = false
            val out = ArrayList<QueuedSmsEntry>(arr.length())
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val sender = obj.optString("sender", "")
                val body = obj.optString("body", "")
                val ts = obj.optLong("receivedAtMs", 0L)
                if (sender.isEmpty() || body.isEmpty()) continue
                var queueId = obj.optString("queueId", "")
                if (queueId.isEmpty()) {
                    queueId = UUID.randomUUID().toString()
                    obj.put("queueId", queueId)
                    mutated = true
                }
                out.add(QueuedSmsEntry(queueId, sender, body, ts))
            }
            if (mutated) {
                writeQueueArrayLocked(context, arr)
            }
            out
        }

        fun ackQueuedIds(context: Context, ids: Set<String>) = synchronized(lock) {
            if (ids.isEmpty()) return@synchronized
            val arr = readQueueArrayLocked(context)
            val remaining = JSONArray()
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val sender = obj.optString("sender", "")
                val body = obj.optString("body", "")
                if (sender.isEmpty() || body.isEmpty()) continue
                val queueId = obj.optString("queueId", "")
                if (queueId.isNotEmpty() && ids.contains(queueId)) continue
                remaining.put(obj)
            }
            writeQueueArrayLocked(context, remaining)
        }

        private fun writeQueueArrayLocked(context: Context, arr: JSONArray) {
            val editor = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
            if (arr.length() == 0) {
                editor.remove(KEY_QUEUE_CT).remove(KEY_QUEUE_IV).commit()
            } else {
                val (ct, iv) =
                    SecureKeyStore.encryptBytes(arr.toString().toByteArray(Charsets.UTF_8))
                editor
                    .putString(KEY_QUEUE_CT, Base64.encodeToString(ct, Base64.NO_WRAP))
                    .putString(KEY_QUEUE_IV, Base64.encodeToString(iv, Base64.NO_WRAP))
                    .commit()
            }
        }

        fun peekQueuedSms(context: Context): List<Map<String, Any>> = synchronized(lock) {
            toMessageList(readQueueArrayLocked(context))
        }

        fun ackQueuedSms(context: Context, count: Int) = synchronized(lock) {
            if (count <= 0) return@synchronized
            val arr = readQueueArrayLocked(context)
            val remaining = JSONArray()
            var removedValid = 0
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val sender = obj.optString("sender", "")
                val body = obj.optString("body", "")
                if (sender.isEmpty() || body.isEmpty()) continue
                if (removedValid < count) {
                    removedValid++
                } else {
                    remaining.put(obj)
                }
            }
            writeQueueArrayLocked(context, remaining)
        }

        private fun toMessageList(arr: JSONArray): List<Map<String, Any>> {
            val out = ArrayList<Map<String, Any>>(arr.length())
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val sender = obj.optString("sender", "")
                val body = obj.optString("body", "")
                val ts = obj.optLong("receivedAtMs", 0L)
                if (sender.isEmpty() || body.isEmpty()) continue
                out.add(
                    mapOf(
                        "sender" to sender,
                        "body" to body,
                        "receivedAtMs" to ts,
                    ),
                )
            }
            return out
        }

        private fun readQueueArrayLocked(context: Context): JSONArray {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val ctB64 = prefs.getString(KEY_QUEUE_CT, null) ?: return JSONArray()
            val ivB64 = prefs.getString(KEY_QUEUE_IV, null) ?: return JSONArray()
            return try {
                val plain = SecureKeyStore.decryptBytes(
                    Base64.decode(ctB64, Base64.NO_WRAP),
                    Base64.decode(ivB64, Base64.NO_WRAP),
                )
                JSONArray(String(plain, Charsets.UTF_8))
            } catch (_: Exception) {
                // shortcut: resets unreadable staging queue on cipher error; inbox rescan recovers missed SMS.
                JSONArray()
            }
        }
    }
}
