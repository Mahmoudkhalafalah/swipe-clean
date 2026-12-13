package com.swipeclean.swipe_clean

import android.app.Activity
import android.content.ContentUris
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.MediaStore
import androidx.annotation.RequiresApi
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "swipeclean/media"
    private val trashRequestCode = 4711
    private var pendingResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "sdkInt" -> result.success(Build.VERSION.SDK_INT)

                    // Total and free bytes of the phone's internal storage.
                    "storageInfo" -> {
                        try {
                            val stat = StatFs(Environment.getDataDirectory().path)
                            result.success(mapOf("total" to stat.totalBytes, "free" to stat.availableBytes))
                        } catch (e: Exception) {
                            result.error("failed", e.message, null)
                        }
                    }

                    "trash" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            val items = call.argument<List<Map<String, String>>>("items") ?: emptyList()
                            requestTrash(items, result)
                        } else {
                            result.success("unsupported")
                        }
                    }

                    // Tells Android's media index that files moved or disappeared.
                    "scanFiles" -> {
                        val paths = call.argument<List<String>>("paths") ?: emptyList()
                        if (paths.isNotEmpty()) {
                            MediaScannerConnection.scanFile(applicationContext, paths.toTypedArray(), null, null)
                        }
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    // Moves media to the system Trash (Android 11+). Android shows one
    // confirmation dialog; items stay restorable for 30 days.
    @RequiresApi(Build.VERSION_CODES.R)
    private fun requestTrash(items: List<Map<String, String>>, result: MethodChannel.Result) {
        if (pendingResult != null) {
            result.error("busy", "A trash request is already open", null)
            return
        }
        val uris = ArrayList<Uri>()
        for (item in items) {
            val id = item["id"]?.toLongOrNull() ?: continue
            val base = if (item["type"] == "video") {
                MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
            } else {
                MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
            }
            uris.add(ContentUris.withAppendedId(base, id))
        }
        if (uris.isEmpty()) {
            result.success("ok")
            return
        }
        try {
            val request = MediaStore.createTrashRequest(contentResolver, uris, true)
            pendingResult = result
            startIntentSenderForResult(request.intentSender, trashRequestCode, null, 0, 0, 0)
        } catch (e: Exception) {
            pendingResult = null
            result.error("failed", e.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == trashRequestCode) {
            pendingResult?.success(if (resultCode == Activity.RESULT_OK) "ok" else "cancelled")
            pendingResult = null
        }
    }
}
