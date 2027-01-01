package com.zeniqdrive.drive

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Environment
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Hosts the Flutter UI and exposes two small platform channels: the Wi-Fi
 * multicast lock needed for local mDNS discovery, and saving finished
 * downloads to the phone's public Downloads folder.
 */
class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "zeniq/native")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquireMulticastLock" -> {
                        try {
                            if (multicastLock == null) {
                                val wifi = applicationContext
                                    .getSystemService(Context.WIFI_SERVICE) as WifiManager
                                val lock = wifi.createMulticastLock("zeniq_discovery")
                                lock.setReferenceCounted(false)
                                lock.acquire()
                                multicastLock = lock
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("multicast_lock", e.message, null)
                        }
                    }
                    "releaseMulticastLock" -> {
                        try {
                            multicastLock?.release()
                            multicastLock = null
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("multicast_lock", e.message, null)
                        }
                    }
                    "saveToDownloads" -> saveToDownloads(call.argument("path"), call.argument("name"), result)
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Copies a file from app storage into the public Downloads folder so the
     * phone's file manager and other apps can see it. Returns the visible path.
     */
    private fun saveToDownloads(sourcePath: String?, name: String?, result: MethodChannel.Result) {
        if (sourcePath == null || sourcePath.isEmpty() || name == null || name.isEmpty()) {
            result.error("save_to_downloads", "Missing file path or name.", null)
            return
        }
        val source = File(sourcePath)
        if (!source.exists() || !source.isFile) {
            result.error("save_to_downloads", "The file does not exist.", null)
            return
        }
        val folder = "ZENIQ Drive"
        val extension = name.substringAfterLast('.', "").lowercase()
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
            ?: "application/octet-stream"
        val resolver = applicationContext.contentResolver
        var uri: Uri? = null
        try {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$folder")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            if (uri == null) {
                result.error("save_to_downloads", "The Downloads folder is not available.", null)
                return
            }
            val output = resolver.openOutputStream(uri)
            if (output == null) {
                resolver.delete(uri, null, null)
                result.error("save_to_downloads", "The file could not be saved.", null)
                return
            }
            output.use { out ->
                source.inputStream().use { input -> input.copyTo(out) }
            }
            val done = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(uri, done, null, null)
            result.success("${Environment.DIRECTORY_DOWNLOADS}/$folder/$name")
        } catch (e: Exception) {
            if (uri != null) {
                try {
                    resolver.delete(uri, null, null)
                } catch (_: Exception) {
                }
            }
            result.error("save_to_downloads", e.message ?: "The file could not be saved.", null)
        }
    }

    override fun onDestroy() {
        try {
            multicastLock?.release()
        } catch (_: Exception) {
        }
        multicastLock = null
        super.onDestroy()
    }
}
