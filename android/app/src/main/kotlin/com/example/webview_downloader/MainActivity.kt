package com.example.webview_downloader

import android.Manifest
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream

class MainActivity : FlutterActivity() {
    private val channelName = "com.example.webview_downloader/storage"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scanFile" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.error("INVALID_ARG", "Path is required", null)
                        } else {
                            MediaScannerConnection.scanFile(
                                applicationContext,
                                arrayOf(path),
                                arrayOf("video/mp4"),
                                null
                            )
                            result.success(true)
                        }
                    }

                    "getStorageInfo" -> {
                        val path = call.argument<String>("path")
                            ?: Environment.getExternalStoragePublicDirectory(
                                Environment.DIRECTORY_DOWNLOADS
                            ).absolutePath
                        try {
                            val target = File(path)
                            val statPath = if (target.exists()) {
                                target.absolutePath
                            } else {
                                Environment.getExternalStorageDirectory().absolutePath
                            }
                            val stat = StatFs(statPath)
                            val freeBytes = stat.availableBlocksLong * stat.blockSizeLong
                            val totalBytes = stat.blockCountLong * stat.blockSizeLong
                            result.success(
                                mapOf(
                                    "freeBytes" to freeBytes,
                                    "totalBytes" to totalBytes
                                )
                            )
                        } catch (e: Exception) {
                            result.success(mapOf("freeBytes" to 0L, "totalBytes" to 0L))
                        }
                    }

                    "requestStoragePermission" -> {
                        val openSettings = call.argument<Boolean>("openSettings") ?: false
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            if (ContextCompat.checkSelfPermission(
                                    this,
                                    Manifest.permission.POST_NOTIFICATIONS
                                ) != PackageManager.PERMISSION_GRANTED
                            ) {
                                ActivityCompat.requestPermissions(
                                    this,
                                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                    1002
                                )
                            }
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            val granted = Environment.isExternalStorageManager()
                            if (!granted && openSettings) {
                                try {
                                    val intent = Intent(
                                        Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                                        Uri.parse("package:$packageName")
                                    )
                                    startActivity(intent)
                                } catch (_: Exception) {
                                    val intent = Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
                                    startActivity(intent)
                                }
                            }
                            result.success(granted)
                        } else {
                            val writeGranted = ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.WRITE_EXTERNAL_STORAGE
                            ) == PackageManager.PERMISSION_GRANTED
                            if (!writeGranted) {
                                ActivityCompat.requestPermissions(
                                    this,
                                    arrayOf(
                                        Manifest.permission.READ_EXTERNAL_STORAGE,
                                        Manifest.permission.WRITE_EXTERNAL_STORAGE
                                    ),
                                    1001
                                )
                            }
                            result.success(writeGranted)
                        }
                    }

                    "startOrUpdateForegroundService" -> {
                        val title = call.argument<String>("title") ?: "Downloading video..."
                        val status = call.argument<String>("status") ?: "Preparing..."
                        val progress = call.argument<Int>("progress") ?: 0
                        val intent = Intent(applicationContext, DownloadForegroundService::class.java).apply {
                            action = DownloadForegroundService.ACTION_START_OR_UPDATE
                            putExtra(DownloadForegroundService.EXTRA_TITLE, title)
                            putExtra(DownloadForegroundService.EXTRA_STATUS, status)
                            putExtra(DownloadForegroundService.EXTRA_PROGRESS, progress)
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            applicationContext.startForegroundService(intent)
                        } else {
                            applicationContext.startService(intent)
                        }
                        result.success(true)
                    }

                    "stopForegroundService" -> {
                        val intent = Intent(applicationContext, DownloadForegroundService::class.java).apply {
                            action = DownloadForegroundService.ACTION_STOP
                        }
                        applicationContext.startService(intent)
                        result.success(true)
                    }

                    "saveToMediaStoreDownloads" -> {
                        val sourcePath = call.argument<String>("sourcePath")
                        val fileName = call.argument<String>("fileName")
                        if (sourcePath.isNullOrEmpty() || fileName.isNullOrEmpty()) {
                            result.error("INVALID_ARG", "sourcePath and fileName required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val sourceFile = File(sourcePath)
                            if (!sourceFile.exists() || sourceFile.length() == 0L) {
                                result.error("INVALID_FILE", "Source file missing or empty", null)
                                return@setMethodCallHandler
                            }

                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                                val values = ContentValues().apply {
                                    put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                                    put(MediaStore.Downloads.MIME_TYPE, "video/mp4")
                                    put(
                                        MediaStore.Downloads.RELATIVE_PATH,
                                        Environment.DIRECTORY_DOWNLOADS
                                    )
                                    put(MediaStore.Downloads.IS_PENDING, 1)
                                }
                                val resolver = applicationContext.contentResolver
                                val uri = resolver.insert(
                                    MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                                    values
                                ) ?: throw IllegalStateException("MediaStore insert returned null")

                                resolver.openOutputStream(uri)?.use { out ->
                                    FileInputStream(sourceFile).use { input ->
                                        input.copyTo(out)
                                    }
                                } ?: throw IllegalStateException("Failed to open MediaStore output stream")

                                values.clear()
                                values.put(MediaStore.Downloads.IS_PENDING, 0)
                                resolver.update(uri, values, null, null)

                                val publicPath = File(
                                    Environment.getExternalStoragePublicDirectory(
                                        Environment.DIRECTORY_DOWNLOADS
                                    ),
                                    fileName
                                ).absolutePath
                                MediaScannerConnection.scanFile(
                                    applicationContext,
                                    arrayOf(publicPath),
                                    arrayOf("video/mp4"),
                                    null
                                )
                                result.success(publicPath)
                            } else {
                                val downloadsDir = Environment.getExternalStoragePublicDirectory(
                                    Environment.DIRECTORY_DOWNLOADS
                                )
                                if (!downloadsDir.exists()) downloadsDir.mkdirs()
                                val destFile = File(downloadsDir, fileName)
                                sourceFile.copyTo(destFile, overwrite = true)
                                MediaScannerConnection.scanFile(
                                    applicationContext,
                                    arrayOf(destFile.absolutePath),
                                    arrayOf("video/mp4"),
                                    null
                                )
                                result.success(destFile.absolutePath)
                            }
                        } catch (e: Exception) {
                            result.error("MEDIASTORE_ERROR", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }
}
