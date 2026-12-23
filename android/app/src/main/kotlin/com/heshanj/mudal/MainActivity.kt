package com.heshanj.mudal

import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Bundle
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_NAME = "com.heshanj.moneyyyy/platform"
        private const val REQUEST_SMS_PERMISSIONS = 7001
        private const val REQUEST_SAVE_CSV = 7002
        private const val DB_FILENAME = "moneyyyy.db"
        private const val EXPORTS_DIR = "exports"
        private const val DEFAULT_CSV_NAME = "moneyyyy-export.csv"
    }

    private val ioExecutor = Executors.newSingleThreadExecutor()
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveContent: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if ((applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) == 0) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler(::handleMethodCall)
    }

    override fun onDestroy() {
        ioExecutor.shutdownNow()
        pendingPermissionResult = null
        pendingSaveResult = null
        pendingSaveContent = null
        super.onDestroy()
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getOrCreateDbKey" -> runAsync(result) {
                SecureKeyStore.getOrCreateDbKey(applicationContext)
            }

            "getDbPath" -> {
                result.success(File(filesDir, DB_FILENAME).absolutePath)
            }

            "hasSmsPermissions" -> {
                result.success(SmsReader.hasPermissions(this))
            }

            "requestSmsPermissions" -> {
                if (SmsReader.hasPermissions(this)) {
                    result.success(true)
                    return
                }
                if (pendingPermissionResult != null) {
                    result.error("PERMISSION_BUSY", "SMS permission request already in progress", null)
                    return
                }
                pendingPermissionResult = result
                ActivityCompat.requestPermissions(
                    this,
                    SmsReader.REQUIRED_PERMISSIONS,
                    REQUEST_SMS_PERMISSIONS,
                )
            }

            "readInboxSms" -> {
                val sinceMs = (call.argument<Number>("sinceMs"))?.toLong() ?: 0L
                runAsync(result) {
                    SmsReader.readInboxSms(applicationContext, sinceMs)
                }
            }

            "peekQueuedSms" -> runAsync(result) {
                SmsReceiver.peekQueuedSms(applicationContext)
            }

            "ackQueuedSms" -> {
                val count = (call.argument<Number>("count"))?.toInt() ?: 0
                runAsync(result) {
                    SmsReceiver.ackQueuedSms(applicationContext, count)
                    true
                }
            }

            "updateWidgetSnapshot" -> {
                val todaySpentMinor = (call.argument<Number>("todaySpentMinor"))?.toLong() ?: 0L
                val todayDateSlst = call.argument<String>("todayDateSlst")
                    ?: WidgetSnapshotStore.currentSlstDate()
                @Suppress("UNCHECKED_CAST")
                val goals = call.argument<List<Map<String, Any?>>>("goals") ?: emptyList()
                WidgetSnapshotStore.saveAndNotify(
                    context = applicationContext,
                    todaySpentMinor = todaySpentMinor,
                    todayDateSlst = todayDateSlst,
                    goals = goals,
                )
                result.success(true)
            }

            "saveCsvWithPicker" -> {
                val filename = sanitizeCsvFilename(call.argument<String>("filename"))
                val content = call.argument<String>("content")
                if (content == null) {
                    result.error("INVALID_ARGS", "content is required", null)
                    return
                }
                if (pendingSaveResult != null) {
                    result.error("PICKER_BUSY", "File picker already open", null)
                    return
                }
                pendingSaveResult = result
                pendingSaveContent = content
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "text/csv"
                    putExtra(Intent.EXTRA_TITLE, filename)
                }
                try {
                    startActivityForResult(intent, REQUEST_SAVE_CSV)
                } catch (e: Exception) {
                    pendingSaveResult = null
                    pendingSaveContent = null
                    result.error("PICKER_ERROR", e.message, null)
                }
            }

            "shareCsv" -> {
                val filename = sanitizeCsvFilename(call.argument<String>("filename"))
                val content = call.argument<String>("content")
                if (content == null) {
                    result.error("INVALID_ARGS", "content is required", null)
                    return
                }
                ioExecutor.execute {
                    try {
                        val exportDir = File(cacheDir, EXPORTS_DIR).apply { mkdirs() }
                        exportDir.listFiles()?.forEach { it.delete() }
                        val file = File(exportDir, filename)
                        file.writeText(content, Charsets.UTF_8)
                        val uri = FileProvider.getUriForFile(
                            applicationContext,
                            "$packageName.fileprovider",
                            file,
                        )
                        runOnUiThread {
                            try {
                                val shareIntent = Intent(Intent.ACTION_SEND).apply {
                                    type = "text/csv"
                                    putExtra(Intent.EXTRA_STREAM, uri)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }
                                startActivity(Intent.createChooser(shareIntent, "Export CSV"))
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("SHARE_ERROR", e.message, null)
                            }
                        }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("SHARE_ERROR", e.message, null) }
                    }
                }
            }

            else -> result.notImplemented()
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == REQUEST_SMS_PERMISSIONS) {
            val callback = pendingPermissionResult
            pendingPermissionResult = null
            val granted = grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED } &&
                SmsReader.hasPermissions(this)
            callback?.success(granted)
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_SAVE_CSV) {
            val callback = pendingSaveResult
            val content = pendingSaveContent
            pendingSaveResult = null
            pendingSaveContent = null
            if (callback == null) return

            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null || content == null) {
                callback.success(false)
                return
            }
            runAsync(callback) {
                contentResolver.openOutputStream(uri, "wt")?.use { stream ->
                    stream.write(content.toByteArray(Charsets.UTF_8))
                } ?: throw IllegalStateException("Unable to open selected document for writing")
                true
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun <T> runAsync(result: MethodChannel.Result, block: () -> T) {
        ioExecutor.execute {
            try {
                val value = block()
                runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                runOnUiThread { result.error("NATIVE_ERROR", e.message, null) }
            }
        }
    }

    private fun sanitizeCsvFilename(raw: String?): String {
        val base = raw?.trim()
            ?.substringAfterLast('/')
            ?.substringAfterLast('\\')
            ?.replace(Regex("[^A-Za-z0-9._-]"), "_")
            ?.trim('.', '_')
            .orEmpty()
        if (base.isEmpty()) return DEFAULT_CSV_NAME
        return if (base.endsWith(".csv", ignoreCase = true)) base else "$base.csv"
    }
}
