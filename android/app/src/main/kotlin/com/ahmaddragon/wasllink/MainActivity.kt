package com.ahmaddragon.wasllink

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.camera2.CameraManager
import android.media.AudioManager
import android.media.RingtoneManager
import android.media.projection.MediaProjectionManager
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.provider.Settings
import android.util.DisplayMetrics
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {

    private val CONTROL_CHANNEL = "com.ahmaddragon.wasllink/control"
    private val FRAME_CHANNEL = "com.ahmaddragon.wasllink/frames"
    private val REQ_SCREEN_CAPTURE = 9001
    private val REQ_NOTIF_PERM = 9002

    private var pendingCaptureResult: MethodChannel.Result? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var frameSink: EventChannel.EventSink? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, FRAME_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    frameSink = events
                    ScreenCaptureService.onLiveFrame = { bytes ->
                        mainHandler.post { frameSink?.success(bytes) }
                    }
                }

                override fun onCancel(arguments: Any?) {
                    ScreenCaptureService.onLiveFrame = null
                    frameSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CONTROL_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkPermissions" -> {
                        val notifOk = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            ContextCompat.checkSelfPermission(
                                this, Manifest.permission.POST_NOTIFICATIONS
                            ) == PackageManager.PERMISSION_GRANTED
                        } else true
                        result.success(
                            mapOf(
                                "accessibility" to (ControlAccessibilityService.instance != null),
                                "screen_capture" to (ScreenCaptureService.instance != null),
                                "notifications" to notifOk
                            )
                        )
                    }

                    "openAccessibilitySettings" -> {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        result.success(true)
                    }

                    "requestNotificationPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                REQ_NOTIF_PERM
                            )
                        }
                        result.success(true)
                    }

                    "requestScreenCapture" -> {
                        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                        pendingCaptureResult = result
                        startActivityForResult(mpm.createScreenCaptureIntent(), REQ_SCREEN_CAPTURE)
                    }

                    "showNotification" -> {
                        val title = call.argument<String>("title") ?: "رسالة من الكمبيوتر"
                        val body = call.argument<String>("body") ?: ""
                        val urgent = call.argument<Boolean>("urgent") ?: false
                        showLocalNotification(title, body, urgent)
                        result.success(true)
                    }

                    "playRingAlert" -> {
                        val duration = (call.argument<Int>("duration") ?: 1800).toLong()
                        triggerRingAlert(duration)
                        result.success(true)
                    }

                    "performGlobalAction" -> {
                        val action = call.argument<String>("action") ?: "home"
                        val ok = ControlAccessibilityService.instance?.performActionByName(action) ?: false
                        result.success(ok)
                    }

                    "injectTap" -> {
                        val x = call.argument<Double>("x") ?: 0.5
                        val y = call.argument<Double>("y") ?: 0.5
                        val ok = ControlAccessibilityService.instance?.performTap(x, y, 65L) ?: false
                        result.success(ok)
                    }

                    "injectLongPress" -> {
                        val x = call.argument<Double>("x") ?: 0.5
                        val y = call.argument<Double>("y") ?: 0.5
                        val ok = ControlAccessibilityService.instance?.performTap(x, y, 600L) ?: false
                        result.success(ok)
                    }

                    "injectSwipe" -> {
                        val x1 = call.argument<Double>("x1") ?: 0.5
                        val y1 = call.argument<Double>("y1") ?: 0.7
                        val x2 = call.argument<Double>("x2") ?: 0.5
                        val y2 = call.argument<Double>("y2") ?: 0.3
                        val dur = (call.argument<Int>("duration") ?: 240).toLong()
                        val ok = ControlAccessibilityService.instance?.performSwipe(x1, y1, x2, y2, dur) ?: false
                        result.success(ok)
                    }

                    "inputText" -> {
                        val text = call.argument<String>("text") ?: ""
                        val ok = ControlAccessibilityService.instance?.inputTextIntoFocusedField(text) ?: false
                        if (!ok) {
                            val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            cm.setPrimaryClip(ClipData.newPlainText("WaslLink", text))
                        }
                        result.success(ok)
                    }

                    "listApps" -> {
                        val pm = packageManager
                        val intent = Intent(Intent.ACTION_MAIN, null).apply {
                            addCategory(Intent.CATEGORY_LAUNCHER)
                        }
                        val apps = pm.queryIntentActivities(intent, 0)
                            .map { ri ->
                                mapOf(
                                    "name" to ri.loadLabel(pm).toString(),
                                    "package" to ri.activityInfo.packageName
                                )
                            }
                            .distinctBy { it["package"] }
                            .sortedBy { it["name"] }
                        result.success(apps)
                    }

                    "launchApp" -> {
                        val pkg = call.argument<String>("package") ?: ""
                        val launchIntent = packageManager.getLaunchIntentForPackage(pkg)
                        if (launchIntent != null) {
                            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(launchIntent)
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    }

                    "adjustVolume" -> {
                        val dir = call.argument<String>("direction") ?: "up"
                        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        when (dir) {
                            "up" -> audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_RAISE, AudioManager.FLAG_SHOW_UI)
                            "down" -> audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_LOWER, AudioManager.FLAG_SHOW_UI)
                            "mute" -> audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_TOGGLE_MUTE, AudioManager.FLAG_SHOW_UI)
                        }
                        result.success(true)
                    }

                    "setRingerMode" -> {
                        val mode = call.argument<String>("mode") ?: "normal"
                        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        try {
                            audio.ringerMode = when (mode) {
                                "vibrate" -> AudioManager.RINGER_MODE_VIBRATE
                                "silent" -> AudioManager.RINGER_MODE_SILENT
                                else -> AudioManager.RINGER_MODE_NORMAL
                            }
                            result.success(true)
                        } catch (_: SecurityException) {
                            result.success(false)
                        }
                    }

                    "toggleTorch" -> {
                        val enable = call.argument<Boolean>("enable") ?: false
                        try {
                            val cm = getSystemService(Context.CAMERA_SERVICE) as CameraManager
                            val camId = cm.cameraIdList.firstOrNull()
                            if (camId != null) {
                                cm.setTorchMode(camId, enable)
                                result.success(true)
                            } else result.success(false)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }

                    "copyToClipboard" -> {
                        val text = call.argument<String>("text") ?: ""
                        val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        cm.setPrimaryClip(ClipData.newPlainText("WaslLink", text))
                        result.success(true)
                    }

                    "saveReceivedFile" -> {
                        val name = call.argument<String>("name") ?: "file.bin"
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes != null) {
                            val savedPath = saveFileLocally(name, bytes)
                            result.success(savedPath)
                        } else {
                            result.success(null)
                        }
                    }

                    "getDeviceStatus" -> {
                        val bm = getSystemService(Context.BATTERY_SERVICE) as BatteryManager
                        val bat = bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
                        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
                        val dm = DisplayMetrics()
                        @Suppress("DEPRECATION")
                        wm.defaultDisplay.getRealMetrics(dm)
                        result.success(
                            mapOf(
                                "battery" to bat,
                                "screen_w" to dm.widthPixels,
                                "screen_h" to dm.heightPixels,
                                "active_app" to ControlAccessibilityService.currentPackageName,
                                "accessibility" to (ControlAccessibilityService.instance != null),
                                "screen_capture" to (ScreenCaptureService.instance != null)
                            )
                        )
                    }

                    "takeSilentScreenshot" -> {
                        val quality = call.argument<Int>("quality") ?: 55
                        val bytes = ScreenCaptureService.instance?.captureSingleFrame(quality, allowCache = true)
                        result.success(bytes)
                    }

                    "startLiveStream" -> {
                        val fps = call.argument<Int>("fps") ?: 6
                        val quality = call.argument<Int>("quality") ?: 45
                        val svc = ScreenCaptureService.instance
                        if (svc != null) {
                            svc.startStreaming(fps, quality)
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    }

                    "stopLiveStream" -> {
                        ScreenCaptureService.instance?.stopStreaming()
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun triggerRingAlert(durationMs: Long) {
        try {
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            val ringtone = RingtoneManager.getRingtone(applicationContext, uri)
            ringtone?.play()
            mainHandler.postDelayed({ ringtone?.stop() }, durationMs.coerceIn(500L, 5000L))
        } catch (_: Exception) {}

        try {
            @Suppress("DEPRECATION")
            val vib = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vib.vibrate(VibrationEffect.createOneShot(600, VibrationEffect.DEFAULT_AMPLITUDE))
            } else {
                @Suppress("DEPRECATION")
                vib.vibrate(600)
            }
        } catch (_: Exception) {}
    }

    private fun saveFileLocally(name: String, bytes: ByteArray): String? {
        return try {
            val safeName = name.replace(Regex("[^a-zA-Z0-9._\\-\\u0600-\\u06FF]"), "_")
            val baseDir = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir
            val folder = File(baseDir, "WaslLink")
            if (!folder.exists()) folder.mkdirs()
            val outFile = File(folder, safeName)
            outFile.writeBytes(bytes)
            outFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun showLocalNotification(title: String, body: String, urgent: Boolean) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channelId = if (urgent) "wasllink_urgent_v2" else "wasllink_normal_v2"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(
                channelId,
                if (urgent) "تنبيهات عاجلة من الكمبيوتر" else "رسائل من الكمبيوتر",
                if (urgent) NotificationManager.IMPORTANCE_HIGH else NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                enableVibration(urgent)
            }
            nm.createNotificationChannel(ch)
        }

        val notif = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(if (urgent) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_DEFAULT)
            .setAutoCancel(true)
            .build()

        nm.notify((System.currentTimeMillis() % 10000).toInt(), notif)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_SCREEN_CAPTURE) {
            if (resultCode == Activity.RESULT_OK && data != null) {
                val svcIntent = Intent(this, ScreenCaptureService::class.java).apply {
                    putExtra(ScreenCaptureService.EXTRA_RESULT_CODE, resultCode)
                    putExtra(ScreenCaptureService.EXTRA_RESULT_DATA, data)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(svcIntent)
                } else {
                    startService(svcIntent)
                }
                pendingCaptureResult?.success(true)
            } else {
                pendingCaptureResult?.success(false)
            }
            pendingCaptureResult = null
        }
    }
}
