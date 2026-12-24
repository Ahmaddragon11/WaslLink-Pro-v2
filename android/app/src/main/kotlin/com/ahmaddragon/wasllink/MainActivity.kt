package com.ahmaddragon.wasllink

import android.accessibilityservice.AccessibilityService
import android.app.Activity
import android.app.ActivityManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.UiModeManager
import android.content.res.Configuration
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.camera2.CameraManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.StatFs
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import android.provider.AlarmClock
import android.provider.MediaStore
import android.provider.Settings
import android.speech.tts.TextToSpeech
import android.util.Base64
import android.view.KeyEvent
import android.view.WindowManager
import android.widget.Toast
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.RandomAccessFile
import java.io.FileOutputStream
import androidx.core.content.FileProvider
import android.webkit.MimeTypeMap
import android.provider.OpenableColumns
import java.util.Locale
import kotlin.math.sqrt

class MainActivity : FlutterActivity(), SensorEventListener {
    private val CONTROL_CHANNEL = "com.ahmaddragon.wasllink/control"
    private val FRAME_CHANNEL = "com.ahmaddragon.wasllink/frames"
    private val EVENT_CHANNEL = "com.ahmaddragon.wasllink/events"
    private val REQ_MEDIA_PROJECTION = 9001
    private val REQ_PICK_FILE = 9002

    private var pendingProjectionResult: MethodChannel.Result? = null
    private var pendingFilePickResult: MethodChannel.Result? = null
    private val incomingStreams = HashMap<String, Pair<File, FileOutputStream>>()
    private var tts: TextToSpeech? = null
    private var activeSiren: Ringtone? = null
    private var torchStrobeRunning = false
    private var mediaPlayer: MediaPlayer? = null
    private var currentTrackTitle: String = ""
    private val mainHandler = Handler(Looper.getMainLooper())

    // مستشعر إنذار الحركة واللمس (Anti-Touch Motion Alarm)
    private var sensorManager: SensorManager? = null
    private var motionAlarmArmed = false
    private var motionAlarmSiren = true
    private var motionThreshold = 2.6f
    private var lastMotionAlertMs = 0L
    private var pendingQrLink: String? = null

    companion object {
        @Volatile
        var eventSink: EventChannel.EventSink? = null

        fun emitNativeEvent(map: Map<String, Any?>) {
            Handler(Looper.getMainLooper()).post {
                try { eventSink?.success(map) } catch (_: Exception) {}
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        extractQrFromIntent(intent)
        tts = TextToSpeech(this) { status ->
            if (status == TextToSpeech.SUCCESS) {
                val ar = tts?.setLanguage(Locale("ar"))
                if (ar == TextToSpeech.LANG_MISSING_DATA || ar == TextToSpeech.LANG_NOT_SUPPORTED) {
                    tts?.setLanguage(Locale.US)
                }
            }
        }
        sensorManager = getSystemService(Context.SENSOR_SERVICE) as SensorManager
        FullScreenBannerActivity.onAcknowledged = { title ->
            emitNativeEvent(mapOf("type" to "banner_ack", "title" to title, "ts" to System.currentTimeMillis()))
        }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, FRAME_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    ScreenCaptureService.frameSink = events
                }
                override fun onCancel(arguments: Any?) {
                    ScreenCaptureService.frameSink = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }
                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CONTROL_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkPermissions" -> {
                        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                        val ignoringBattery = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            pm.isIgnoringBatteryOptimizations(packageName)
                        } else true
                        val overlayOk = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            Settings.canDrawOverlays(this)
                        } else true
                        val writeSettingsOk = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            Settings.System.canWrite(this)
                        } else true
                        result.success(mapOf(
                            "accessibility" to (ControlAccessibilityService.instance != null),
                            "screenCapture" to ScreenCaptureService.isRunning,
                            "backgroundService" to WaslBackgroundService.isRunning,
                            "ignoringBattery" to ignoringBattery,
                            "overlay" to overlayOk,
                            "writeSettings" to writeSettingsOk,
                            "motionAlarm" to motionAlarmArmed,
                            "sdkInt" to Build.VERSION.SDK_INT
                        ))
                    }
                    "openAccessibilitySettings" -> {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        })
                        result.success(true)
                    }
                    "openSystemSettings" -> {
                        val section = call.argument<String>("section") ?: "accessibility"
                        openSettingsSection(section)
                        result.success(true)
                    }
                    "requestNotificationPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            ActivityCompat.requestPermissions(this, arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 101)
                        }
                        result.success(true)
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            try {
                                val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                    data = Uri.parse("package:$packageName")
                                }
                                startActivity(intent)
                            } catch (_: Exception) {
                                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                            }
                        }
                        result.success(true)
                    }
                    "setPersistentBackground" -> {
                        val enable = call.argument<Boolean>("enable") ?: true
                        val svcIntent = Intent(this, WaslBackgroundService::class.java)
                        if (enable) {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(svcIntent)
                            else startService(svcIntent)
                        } else {
                            stopService(svcIntent)
                        }
                        result.success(true)
                    }
                    "requestScreenCapture" -> {
                        val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as android.media.projection.MediaProjectionManager
                        pendingProjectionResult = result
                        startActivityForResult(mgr.createScreenCaptureIntent(), REQ_MEDIA_PROJECTION)
                    }
                    "getDeepDiagnostics" -> result.success(collectDeepDiagnostics())
                    "getDeviceStatus" -> result.success(collectDeepDiagnostics())
                    "showNotification" -> {
                        val title = call.argument<String>("title") ?: "وصل لينك"
                        val body = call.argument<String>("body") ?: ""
                        val urgent = call.argument<Boolean>("urgent") ?: false
                        showLocalNotification(title, body, urgent)
                        result.success(true)
                    }
                    "showFullScreenBanner" -> {
                        val title = call.argument<String>("title") ?: "تنبيه من الكمبيوتر"
                        val body = call.argument<String>("body") ?: ""
                        val sound = call.argument<Boolean>("sound") ?: true
                        val intent = Intent(this, FullScreenBannerActivity::class.java).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                            putExtra("title", title)
                            putExtra("body", body)
                            putExtra("sound", sound)
                        }
                        startActivity(intent)
                        result.success(true)
                    }
                    "showFloatingNote" -> {
                        val text = call.argument<String>("text") ?: ""
                        mainHandler.post {
                            Toast.makeText(applicationContext, text, Toast.LENGTH_LONG).show()
                        }
                        showLocalNotification("ملاحظة سريعة", text, false)
                        result.success(true)
                    }
                    "triggerFakeCall" -> {
                        val caller = call.argument<String>("caller") ?: "الكمبيوتر"
                        val subtitle = call.argument<String>("subtitle") ?: "مكالمة واردة..."
                        val intent = Intent(this, FakeCallActivity::class.java).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                            putExtra("caller", caller)
                            putExtra("subtitle", subtitle)
                        }
                        startActivity(intent)
                        result.success(true)
                    }
                    "speakText" -> {
                        val text = call.argument<String>("text") ?: ""
                        val loud = call.argument<Boolean>("loud") ?: false
                        if (loud) {
                            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                            am.setStreamVolume(AudioManager.STREAM_MUSIC, am.getStreamMaxVolume(AudioManager.STREAM_MUSIC), 0)
                        }
                        try { tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "wasl_${System.currentTimeMillis()}") } catch (_: Exception) {}
                        result.success(true)
                    }
                    "setSystemAlarm" -> {
                        val hour = call.argument<Int>("hour") ?: 7
                        val minute = call.argument<Int>("minute") ?: 0
                        val label = call.argument<String>("label") ?: "منبه وصل لينك"
                        val intent = Intent(AlarmClock.ACTION_SET_ALARM).apply {
                            putExtra(AlarmClock.EXTRA_HOUR, hour)
                            putExtra(AlarmClock.EXTRA_MINUTES, minute)
                            putExtra(AlarmClock.EXTRA_MESSAGE, label)
                            putExtra(AlarmClock.EXTRA_SKIP_UI, true)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        try {
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "setStreamConfig" -> {
                        val fps = call.argument<Int>("fps") ?: 5
                        val quality = call.argument<Int>("quality") ?: 48
                        val maxWidth = call.argument<Int>("maxWidth") ?: 540
                        ScreenCaptureService.instance?.updateConfig(fps, quality, maxWidth)
                        result.success(true)
                    }
                    "captureSingleFrame" -> {
                        val silent = call.argument<Boolean>("silent") ?: true
                        val bytes = ScreenCaptureService.instance?.captureSingleFrame()
                        if (bytes != null) {
                            result.success(bytes)
                        } else if (silent && ControlAccessibilityService.instance != null) {
                            ControlAccessibilityService.instance?.takeSilentScreenshot { b ->
                                mainHandler.post { result.success(b) }
                            }
                        } else {
                            result.success(null)
                        }
                    }
                    "startLiveStream" -> {
                        val fps = call.argument<Int>("fps") ?: 5
                        val quality = call.argument<Int>("quality") ?: 46
                        val maxWidth = call.argument<Int>("maxWidth") ?: 540
                        val started = ScreenCaptureService.instance?.startStream(fps, quality, maxWidth) ?: false
                        result.success(started)
                    }
                    "stopLiveStream" -> {
                        ScreenCaptureService.instance?.stopStream()
                        result.success(true)
                    }
                    "performTap" -> {
                        val x = (call.argument<Number>("x") ?: 0.5).toFloat()
                        val y = (call.argument<Number>("y") ?: 0.5).toFloat()
                        result.success(ControlAccessibilityService.instance?.tapNormalized(x, y, 55L) ?: false)
                    }
                    "performLongPress" -> {
                        val x = (call.argument<Number>("x") ?: 0.5).toFloat()
                        val y = (call.argument<Number>("y") ?: 0.5).toFloat()
                        result.success(ControlAccessibilityService.instance?.tapNormalized(x, y, 650L) ?: false)
                    }
                    "performSwipe" -> {
                        val x1 = (call.argument<Number>("x1") ?: 0.5).toFloat()
                        val y1 = (call.argument<Number>("y1") ?: 0.5).toFloat()
                        val x2 = (call.argument<Number>("x2") ?: 0.5).toFloat()
                        val y2 = (call.argument<Number>("y2") ?: 0.2).toFloat()
                        val dur = (call.argument<Number>("durationMs") ?: 260).toLong()
                        result.success(ControlAccessibilityService.instance?.swipeNormalized(x1, y1, x2, y2, dur) ?: false)
                    }
                    "performSmoothPath" -> {
                        val rawPts = call.argument<List<Map<String, Any>>>("points") ?: emptyList()
                        val dur = (call.argument<Number>("durationMs") ?: 220).toLong()
                        val pts = rawPts.mapNotNull { m ->
                            val x = (m["x"] as? Number)?.toFloat()
                            val y = (m["y"] as? Number)?.toFloat()
                            if (x != null && y != null) Pair(x, y) else null
                        }
                        result.success(ControlAccessibilityService.instance?.performSmoothPath(pts, dur) ?: false)
                    }
                    "wakeScreenOnly" -> {
                        val swipeUp = call.argument<Boolean>("swipeUp") ?: false
                        val svc = ControlAccessibilityService.instance
                        if (svc != null) {
                            svc.wakeScreen()
                            if (swipeUp) {
                                mainHandler.postDelayed({ svc.swipeNormalized(0.5f, 0.84f, 0.5f, 0.24f, 320L) }, 380L)
                            }
                            result.success(true)
                        } else {
                            wakeScreenFallback()
                            result.success(true)
                        }
                    }
                    "unlockPhoneWithPin" -> {
                        val pin = call.argument<String>("pin") ?: ""
                        val launchPkg = call.argument<String>("launchPkg")
                        val svc = ControlAccessibilityService.instance
                        if (svc == null) {
                            result.success(false)
                        } else {
                            svc.wakeAndUnlockWithPin(pin) { ok ->
                                if (ok && !launchPkg.isNullOrBlank()) {
                                    mainHandler.postDelayed({ launchPackage(launchPkg) }, 650L)
                                }
                                mainHandler.post { result.success(ok) }
                            }
                        }
                    }
                    "unlockPhoneWithPattern" -> {
                        val raw = call.argument<List<Number>>("pattern") ?: emptyList()
                        val nodes = raw.map { it.toInt() }
                        val launchPkg = call.argument<String>("launchPkg")
                        val svc = ControlAccessibilityService.instance
                        if (svc == null) {
                            result.success(false)
                        } else {
                            svc.wakeAndUnlockWithPattern(nodes) { ok ->
                                if (ok && !launchPkg.isNullOrBlank()) {
                                    mainHandler.postDelayed({ launchPackage(launchPkg) }, 650L)
                                }
                                mainHandler.post { result.success(ok) }
                            }
                        }
                    }
                    "setMotionAlarm" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val siren = call.argument<Boolean>("siren") ?: true
                        val threshold = (call.argument<Number>("sensitivity") ?: 2.6).toFloat()
                        toggleMotionAlarm(enabled, siren, threshold)
                        result.success(motionAlarmArmed)
                    }
                    "setScreenBrightness" -> {
                        val percent = (call.argument<Int>("percent") ?: 50).coerceIn(5, 100)
                        val ok = applyScreenBrightness(percent)
                        result.success(ok)
                    }
                    "performGlobalAction" -> {
                        val act = call.argument<String>("action") ?: ""
                        val code = when (act) {
                            "home" -> AccessibilityService.GLOBAL_ACTION_HOME
                            "back" -> AccessibilityService.GLOBAL_ACTION_BACK
                            "recents" -> AccessibilityService.GLOBAL_ACTION_RECENTS
                            "notifications" -> AccessibilityService.GLOBAL_ACTION_NOTIFICATIONS
                            "quick_settings" -> AccessibilityService.GLOBAL_ACTION_QUICK_SETTINGS
                            "lock_screen" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) AccessibilityService.GLOBAL_ACTION_LOCK_SCREEN else -1
                            "split_screen" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) AccessibilityService.GLOBAL_ACTION_TOGGLE_SPLIT_SCREEN else -1
                            "power_dialog" -> AccessibilityService.GLOBAL_ACTION_POWER_DIALOG
                            else -> -1
                        }
                        result.success(if (code != -1) (ControlAccessibilityService.instance?.performGlobal(code) ?: false) else false)
                    }
                    "inputText" -> {
                        val text = call.argument<String>("text") ?: ""
                        result.success(ControlAccessibilityService.instance?.inputText(text) ?: false)
                    }
                    "setClipboard" -> {
                        val text = call.argument<String>("text") ?: ""
                        val cb = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        cb.setPrimaryClip(ClipData.newPlainText("WaslLink", text))
                        result.success(true)
                    }
                    "getClipboard" -> {
                        val cb = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        val txt = cb.primaryClip?.getItemAt(0)?.coerceToText(this)?.toString() ?: ""
                        result.success(txt)
                    }
                    "setVolumeChannel" -> {
                        val ch = call.argument<String>("channel") ?: "music"
                        val percent = (call.argument<Int>("percent") ?: 50).coerceIn(0, 100)
                        val stream = when (ch) {
                            "ring" -> AudioManager.STREAM_RING
                            "alarm" -> AudioManager.STREAM_ALARM
                            else -> AudioManager.STREAM_MUSIC
                        }
                        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val max = am.getStreamMaxVolume(stream)
                        am.setStreamVolume(stream, (max * percent) / 100, 0)
                        result.success(true)
                    }
                    "setRingerMode" -> {
                        val mode = call.argument<String>("mode") ?: "normal"
                        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        try {
                            am.ringerMode = when (mode) {
                                "vibrate" -> AudioManager.RINGER_MODE_VIBRATE
                                "silent" -> AudioManager.RINGER_MODE_SILENT
                                else -> AudioManager.RINGER_MODE_NORMAL
                            }
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "vibratePattern" -> {
                        val pattern = call.argument<String>("pattern") ?: "gentle"
                        triggerVibration(pattern)
                        result.success(true)
                    }
                    "setKeepScreenAwake" -> {
                        val enable = call.argument<Boolean>("enable") ?: false
                        mainHandler.post {
                            if (enable) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(true)
                    }
                    "setLockGuard" -> {
                        ControlAccessibilityService.lockGuardEnabled = call.argument<Boolean>("enable") ?: false
                        result.success(true)
                    }
                    "setFocusGuard" -> {
                        val pkg = call.argument<String>("package")
                        ControlAccessibilityService.focusGuardTarget = if (pkg.isNullOrBlank()) null else pkg
                        result.success(true)
                    }
                    "toggleTorch" -> {
                        val on = call.argument<Boolean>("on") ?: false
                        torchStrobeRunning = false
                        setTorch(on)
                        result.success(true)
                    }
                    "triggerTorchStrobe" -> {
                        val cycles = (call.argument<Int>("cycles") ?: 6).coerceIn(1, 20)
                        startTorchStrobe(cycles)
                        result.success(true)
                    }
                    "triggerSiren" -> {
                        val play = call.argument<Boolean>("play") ?: true
                        toggleSiren(play)
                        result.success(true)
                    }
                    "mediaKey" -> {
                        val key = call.argument<String>("key") ?: "play_pause"
                        sendMediaKey(key)
                        result.success(true)
                    }
                    "listInstalledApps" -> result.success(listLaunchableApps())
                    "launchApp" -> {
                        val pkg = call.argument<String>("package") ?: ""
                        result.success(launchPackage(pkg))
                    }
                    "openUrl" -> {
                        val url = call.argument<String>("url") ?: ""
                        try {
                            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) })
                            result.success(true)
                        } catch (_: Exception) { result.success(false) }
                    }
                    "listAudioTracks" -> result.success(listLocalAudioTracks())
                    "playLocalTrack" -> {
                        val path = call.argument<String>("path") ?: ""
                        val title = call.argument<String>("title") ?: ""
                        result.success(playAudioFile(path, title))
                    }
                    "pauseLocalTrack" -> {
                        try {
                            if (mediaPlayer?.isPlaying == true) mediaPlayer?.pause() else mediaPlayer?.start()
                            result.success(true)
                        } catch (_: Exception) { result.success(false) }
                    }
                    "stopLocalTrack" -> {
                        try {
                            mediaPlayer?.stop(); mediaPlayer?.release(); mediaPlayer = null; currentTrackTitle = ""
                            result.success(true)
                        } catch (_: Exception) { result.success(false) }
                    }
                    "listPhoneFiles" -> {
                        val category = call.argument<String>("category") ?: "all"
                        result.success(listCategorizedFiles(category))
                    }
                    "readFileBase64" -> {
                        val path = call.argument<String>("path") ?: ""
                        try {
                            val f = File(path).canonicalFile
                            val allowedRoots = listOf(
                                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
                                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS),
                                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC),
                                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DCIM)
                            ).mapNotNull { try { it?.canonicalPath } catch (_: Exception) { null } }
                            val inAllowed = allowedRoots.any { root -> f.path.startsWith(root) }
                            if (inAllowed && f.isFile && f.exists() && f.length() <= 15 * 1024 * 1024) {
                                result.success(Base64.encodeToString(f.readBytes(), Base64.NO_WRAP))
                            } else result.success(null)
                        } catch (_: Exception) { result.success(null) }
                    }
                    "saveReceivedFile" -> {
                        val name = call.argument<String>("name") ?: "file.bin"
                        val b64 = call.argument<String>("b64") ?: ""
                        result.success(saveIncomingFile(name, b64))
                    }
                    "isTvDevice" -> {
                        val uiMode = getSystemService(Context.UI_MODE_SERVICE) as UiModeManager
                        val isTv = uiMode.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
                            packageManager.hasSystemFeature("android.software.leanback")
                        result.success(isTv)
                    }
                    "tvRemoteKey" -> {
                        val key = call.argument<String>("key") ?: ""
                        result.success(performTvRemoteAction(key))
                    }

                    "pickLocalFile" -> {
                        pendingFilePickResult = result
                        try {
                            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "*/*"
                            }
                            startActivityForResult(intent, REQ_PICK_FILE)
                        } catch (_: Exception) {
                            pendingFilePickResult = null
                            result.success(null)
                        }
                    }
                    "readFileChunk" -> {
                        val path = call.argument<String>("path") ?: ""
                        val offset = (call.argument<Number>("offset") ?: 0).toLong()
                        val length = (call.argument<Number>("length") ?: 262144).toInt().coerceIn(1024, 1024 * 1024)
                        result.success(readChunkBase64(path, offset, length))
                    }
                    "beginIncomingFile" -> {
                        val id = call.argument<String>("id") ?: ""
                        val name = call.argument<String>("name") ?: "file.bin"
                        result.success(beginIncomingStream(id, name))
                    }
                    "appendIncomingChunk" -> {
                        val id = call.argument<String>("id") ?: ""
                        val b64 = call.argument<String>("b64") ?: ""
                        result.success(appendIncomingStream(id, b64))
                    }
                    "finishIncomingFile" -> {
                        val id = call.argument<String>("id") ?: ""
                        result.success(finishIncomingStream(id))
                    }
                    "cancelIncomingFile" -> {
                        val id = call.argument<String>("id") ?: ""
                        cancelIncomingStream(id)
                        result.success(true)
                    }
                    "listReceivedFiles" -> {
                        result.success(listWaslReceivedFiles())
                    }
                    "openLocalFile" -> {
                        val path = call.argument<String>("path") ?: ""
                        result.success(openLocalFileExternal(path))
                    }
                    "deleteLocalFile" -> {
                        val path = call.argument<String>("path") ?: ""
                        result.success(deleteWaslReceivedFile(path))
                    }
                    "getInitialQrLink" -> {
                        val link = pendingQrLink
                        pendingQrLink = null
                        result.success(link)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun openSettingsSection(section: String) {
        try {
            val intent = when (section) {
                "overlay" -> Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))
                "write_settings" -> Intent(Settings.ACTION_MANAGE_WRITE_SETTINGS, Uri.parse("package:$packageName"))
                "battery" -> Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                "miui_autostart", "autostart" -> Intent().apply {
                    component = ComponentName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity")
                }
                else -> Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
            }
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
        } catch (_: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                })
            } catch (_: Exception) {}
        }
    }

    @Suppress("DEPRECATION")
    private fun wakeScreenFallback() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            val wl = pm.newWakeLock(
                PowerManager.FULL_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP or PowerManager.ON_AFTER_RELEASE,
                "WaslLink::FallbackWake"
            )
            wl.acquire(4000L)
        } catch (_: Exception) {}
    }

    private fun toggleMotionAlarm(enable: Boolean, siren: Boolean, threshold: Float) {
        motionAlarmArmed = enable
        motionAlarmSiren = siren
        motionThreshold = threshold.coerceIn(1.2f, 8.0f)
        val sm = sensorManager ?: return
        val accel = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return
        sm.unregisterListener(this)
        if (enable) {
            sm.registerListener(this, accel, SensorManager.SENSOR_DELAY_NORMAL)
        }
    }

    override fun onSensorChanged(event: SensorEvent?) {
        if (!motionAlarmArmed || event?.sensor?.type != Sensor.TYPE_ACCELEROMETER) return
        val x = event.values[0]
        val y = event.values[1]
        val z = event.values[2]
        val accel = sqrt((x * x + y * y + z * z).toDouble()).toFloat()
        val delta = kotlin.math.abs(accel - SensorManager.GRAVITY_EARTH)
        val now = System.currentTimeMillis()
        if (delta > motionThreshold && now - lastMotionAlertMs > 3500L) {
            lastMotionAlertMs = now
            emitNativeEvent(mapOf(
                "type" to "motion_alert",
                "delta" to delta.toDouble(),
                "ts" to now
            ))
            if (motionAlarmSiren) {
                triggerVibration("sos")
                toggleSiren(true)
                mainHandler.postDelayed({ toggleSiren(false) }, 3500L)
            }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    private fun applyScreenBrightness(percent: Int): Boolean {
        val value = (percent * 255) / 100
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && Settings.System.canWrite(this)) {
                Settings.System.putInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS_MODE, Settings.System.SCREEN_BRIGHTNESS_MODE_MANUAL)
                Settings.System.putInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, value)
                true
            } else {
                mainHandler.post {
                    val lp = window.attributes
                    lp.screenBrightness = percent / 100f
                    window.attributes = lp
                }
                false
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun collectDeepDiagnostics(): Map<String, Any> {
        val ifilter = IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        val bStatus = registerReceiver(null, ifilter)
        val level = bStatus?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = bStatus?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val batteryPct = if (level >= 0) (level * 100) / scale else 0
        val status = bStatus?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val isCharging = status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL
        val tempTenths = bStatus?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) ?: 0
        val tempC = tempTenths / 10.0

        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val mi = ActivityManager.MemoryInfo()
        am.getMemoryInfo(mi)
        val totalRamMb = (mi.totalMem / (1024 * 1024)).toInt()
        val availRamMb = (mi.availMem / (1024 * 1024)).toInt()
        val usedRamMb = (totalRamMb - availRamMb).coerceAtLeast(0)

        val stat = StatFs(Environment.getDataDirectory().path)
        val totalGb = (stat.totalBytes / (1024.0 * 1024.0 * 1024.0))
        val freeGb = (stat.availableBytes / (1024.0 * 1024.0 * 1024.0))

        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        fun pct(stream: Int): Int {
            val max = audio.getStreamMaxVolume(stream).coerceAtLeast(1)
            return (audio.getStreamVolume(stream) * 100) / max
        }
        val ringerMode = when (audio.ringerMode) {
            AudioManager.RINGER_MODE_SILENT -> "silent"
            AudioManager.RINGER_MODE_VIBRATE -> "vibrate"
            else -> "normal"
        }

        val wifiMgr = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        val rssi = try { wifiMgr.connectionInfo?.rssi ?: -100 } catch (_: Exception) { -100 }
        val wifiPct = WifiManager.calculateSignalLevel(rssi, 100)

        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        val screenOn = pm.isInteractive
        val uptimeMin = (SystemClock.elapsedRealtime() / 60000L).toInt()

        return mapOf(
            "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "android" to "Android ${Build.VERSION.RELEASE}",
            "battery" to batteryPct,
            "charging" to isCharging,
            "tempC" to tempC,
            "ramUsedMb" to usedRamMb,
            "ramTotalMb" to totalRamMb,
            "storageFreeGb" to String.format(Locale.US, "%.1f", freeGb),
            "storageTotalGb" to String.format(Locale.US, "%.1f", totalGb),
            "wifiPct" to wifiPct,
            "volMusic" to pct(AudioManager.STREAM_MUSIC),
            "volRing" to pct(AudioManager.STREAM_RING),
            "volAlarm" to pct(AudioManager.STREAM_ALARM),
            "ringerMode" to ringerMode,
            "screenOn" to screenOn,
            "uptimeMin" to uptimeMin,
            "motionAlarm" to motionAlarmArmed,
            "activeApp" to ControlAccessibilityService.currentPackage,
            "nowPlaying" to currentTrackTitle
        )
    }

    private fun showLocalNotification(title: String, body: String, urgent: Boolean) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val chId = if (urgent) "wasl_urgent_v5" else "wasl_info_v5"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(chId, if (urgent) "تنبيهات عاجلة" else "إشعارات وصل لينك",
                if (urgent) NotificationManager.IMPORTANCE_HIGH else NotificationManager.IMPORTANCE_DEFAULT)
            nm.createNotificationChannel(ch)
        }
        val n = NotificationCompat.Builder(this, chId)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(if (urgent) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_DEFAULT)
            .setAutoCancel(true)
            .build()
        nm.notify((System.currentTimeMillis() % 99999).toInt(), n)
    }

    @Suppress("DEPRECATION")
    private fun triggerVibration(pattern: String) {
        val vib = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        val timings = when (pattern) {
            "triple" -> longArrayOf(0, 120, 90, 120, 90, 180)
            "sos" -> longArrayOf(0, 120, 80, 120, 80, 120, 200, 350, 100, 350, 100, 350)
            "heartbeat" -> longArrayOf(0, 80, 80, 160, 420, 80, 80, 160)
            else -> longArrayOf(0, 180)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vib.vibrate(VibrationEffect.createWaveform(timings, -1))
        } else {
            vib.vibrate(timings, -1)
        }
    }

    private fun setTorch(on: Boolean) {
        try {
            val cm = getSystemService(Context.CAMERA_SERVICE) as CameraManager
            val id = cm.cameraIdList.firstOrNull() ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) cm.setTorchMode(id, on)
        } catch (_: Exception) {}
    }

    private fun startTorchStrobe(cycles: Int) {
        torchStrobeRunning = true
        Thread {
            for (i in 0 until cycles) {
                if (!torchStrobeRunning) break
                setTorch(true); Thread.sleep(160)
                setTorch(false); Thread.sleep(160)
            }
            setTorch(false)
            torchStrobeRunning = false
        }.start()
    }

    private fun toggleSiren(play: Boolean) {
        try {
            activeSiren?.stop()
            activeSiren = null
            if (play) {
                val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                am.setStreamVolume(AudioManager.STREAM_ALARM, am.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
                val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                    ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                val rt = RingtoneManager.getRingtone(applicationContext, uri)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                    rt.audioAttributes = AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                }
                rt.play()
                activeSiren = rt
            }
        } catch (_: Exception) {}
    }

    private fun sendMediaKey(key: String) {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val code = when (key) {
            "next" -> KeyEvent.KEYCODE_MEDIA_NEXT
            "prev" -> KeyEvent.KEYCODE_MEDIA_PREVIOUS
            else -> KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
        }
        am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
        am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
    }

    private fun listLaunchableApps(): List<Map<String, String>> {
        val pm = packageManager
        val intent = Intent(Intent.ACTION_MAIN, null).apply { addCategory(Intent.CATEGORY_LAUNCHER) }
        val apps = pm.queryIntentActivities(intent, 0)
        return apps.mapNotNull { ri ->
            val pkg = ri.activityInfo?.packageName ?: return@mapNotNull null
            val name = ri.loadLabel(pm)?.toString() ?: pkg
            mapOf("name" to name, "package" to pkg)
        }.sortedBy { it["name"] }.take(80)
    }

    private fun launchPackage(pkg: String): Boolean {
        return try {
            val intent = packageManager.getLaunchIntentForPackage(pkg) ?: return false
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            true
        } catch (_: Exception) { false }
    }

    private fun listLocalAudioTracks(): List<Map<String, Any>> {
        val out = mutableListOf<Map<String, Any>>()
        try {
            val proj = arrayOf(MediaStore.Audio.Media.TITLE, MediaStore.Audio.Media.ARTIST, MediaStore.Audio.Media.DATA, MediaStore.Audio.Media.DURATION)
            contentResolver.query(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, proj, "${MediaStore.Audio.Media.IS_MUSIC}!=0", null, "${MediaStore.Audio.Media.DATE_ADDED} DESC")?.use { c ->
                while (c.moveToNext() && out.size < 60) {
                    val path = c.getString(2) ?: continue
                    out.add(mapOf(
                        "title" to (c.getString(0) ?: File(path).name),
                        "artist" to (c.getString(1) ?: "غير معروف"),
                        "path" to path,
                        "duration" to c.getLong(3)
                    ))
                }
            }
        } catch (_: Exception) {}
        return out
    }

    private fun playAudioFile(path: String, title: String): Boolean {
        return try {
            mediaPlayer?.stop(); mediaPlayer?.release()
            mediaPlayer = MediaPlayer().apply {
                setDataSource(path)
                prepare()
                start()
            }
            currentTrackTitle = title.ifEmpty { File(path).name }
            true
        } catch (_: Exception) { false }
    }

    private fun listCategorizedFiles(category: String): List<Map<String, Any>> {
        val dirs = listOf(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS),
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC)
        )
        val imgExt = setOf("jpg", "jpeg", "png", "webp", "gif")
        val audExt = setOf("mp3", "wav", "m4a", "ogg", "flac")
        val docExt = setOf("pdf", "txt", "doc", "docx", "zip", "apk", "xlsx")
        val list = mutableListOf<Map<String, Any>>()
        for (d in dirs) {
            if (d == null || !d.exists()) continue
            d.listFiles()?.sortedByDescending { it.lastModified() }?.take(35)?.forEach { f ->
                if (f.isFile) {
                    val ext = f.extension.lowercase(Locale.US)
                    val cat = when {
                        imgExt.contains(ext) -> "images"
                        audExt.contains(ext) -> "audio"
                        docExt.contains(ext) -> "docs"
                        else -> "other"
                    }
                    if (category == "all" || category == cat) {
                        list.add(mapOf(
                            "name" to f.name,
                            "path" to f.absolutePath,
                            "size" to f.length(),
                            "category" to cat
                        ))
                    }
                }
            }
        }
        return list.take(80)
    }

    private fun saveIncomingFile(name: String, b64: String): String? {
        return try {
            val baseName = File(name).name.replace(Regex("[<>:\"/\\\\|?*]"), "_").replace("..", "_")
            val safe = if (baseName.isBlank()) "received_file.bin" else baseName
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "WaslLink").canonicalFile
            if (!dir.exists()) dir.mkdirs()
            val out = File(dir, safe).canonicalFile
            if (!out.path.startsWith(dir.path)) return null
            out.writeBytes(Base64.decode(b64, Base64.DEFAULT))
            out.absolutePath
        } catch (_: Exception) { null }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PICK_FILE) {
            val cb = pendingFilePickResult
            pendingFilePickResult = null
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                val uri = data.data!!
                try {
                    var name = "selected_file.bin"
                    var size = 0L
                    contentResolver.query(uri, null, null, null, null)?.use { c ->
                        val nameIdx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        val sizeIdx = c.getColumnIndex(OpenableColumns.SIZE)
                        if (c.moveToFirst()) {
                            if (nameIdx >= 0) name = c.getString(nameIdx) ?: name
                            if (sizeIdx >= 0) size = c.getLong(sizeIdx)
                        }
                    }
                    val safeName = name.replace(Regex("[<>:\"/\\|?*]"), "_")
                    val cacheDir = File(cacheDir, "wasl_picked").apply { if (!exists()) mkdirs() }
                    val outFile = File(cacheDir, "${System.currentTimeMillis()}_$safeName")
                    contentResolver.openInputStream(uri)?.use { inp ->
                        FileOutputStream(outFile).use { out -> inp.copyTo(out) }
                    }
                    cb?.success(mapOf("name" to safeName, "path" to outFile.absolutePath, "size" to outFile.length()))
                } catch (_: Exception) {
                    cb?.success(null)
                }
            } else {
                cb?.success(null)
            }
            return
        }
        if (requestCode == REQ_MEDIA_PROJECTION) {
            if (resultCode == Activity.RESULT_OK && data != null) {
                val svc = Intent(this, ScreenCaptureService::class.java).apply {
                    putExtra("resultCode", resultCode)
                    putExtra("data", data)
                }
                val pending = pendingProjectionResult
                pendingProjectionResult = null
                var replied = false
                ScreenCaptureService.onStateChanged = { active, _ ->
                    if (!replied) {
                        replied = true
                        mainHandler.post { pending?.success(active) }
                    }
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(svc)
                else startService(svc)
                // مهلة أمان إذا تأخرت الخدمة في الرد
                mainHandler.postDelayed({
                    if (!replied) {
                        replied = true
                        pending?.success(ScreenCaptureService.isRunning)
                    }
                }, 2800L)
            } else {
                val pending = pendingProjectionResult
                pendingProjectionResult = null
                pending?.success(false)
            }
        }
    }

    private fun performTvRemoteAction(key: String): Boolean {
        val acc = ControlAccessibilityService.instance
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        return when (key) {
            "power" -> acc?.performGlobal(AccessibilityService.GLOBAL_ACTION_LOCK_SCREEN) ?: false
            "home" -> acc?.performGlobal(AccessibilityService.GLOBAL_ACTION_HOME) ?: false
            "back" -> acc?.performGlobal(AccessibilityService.GLOBAL_ACTION_BACK) ?: false
            "menu", "settings" -> {
                try {
                    startActivity(Intent(Settings.ACTION_SETTINGS).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) })
                    true
                } catch (_: Exception) { false }
            }
            "recents" -> acc?.performGlobal(AccessibilityService.GLOBAL_ACTION_RECENTS) ?: false
            "up", "down", "left", "right", "ok" -> acc?.tvNavigate(key) ?: false
            "notifications" -> acc?.performGlobal(AccessibilityService.GLOBAL_ACTION_NOTIFICATIONS) ?: false
            "quick_settings" -> acc?.performGlobal(AccessibilityService.GLOBAL_ACTION_QUICK_SETTINGS) ?: false
            "rewind" -> { dispatchMediaCode(KeyEvent.KEYCODE_MEDIA_REWIND); true }
            "fast_forward" -> { dispatchMediaCode(KeyEvent.KEYCODE_MEDIA_FAST_FORWARD); true }
            "stop" -> { dispatchMediaCode(KeyEvent.KEYCODE_MEDIA_STOP); true }
            "vol_up" -> { am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_RAISE, AudioManager.FLAG_SHOW_UI); true }
            "vol_down" -> { am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_LOWER, AudioManager.FLAG_SHOW_UI); true }
            "vol_mute", "mute" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_TOGGLE_MUTE, AudioManager.FLAG_SHOW_UI)
                } else {
                    am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_LOWER, AudioManager.FLAG_SHOW_UI)
                }
                true
            }
            "play_pause" -> { sendMediaKey("play_pause"); true }
            "next", "ch_up" -> { sendMediaKey("next"); true }
            "prev", "ch_down" -> { sendMediaKey("prev"); true }
            "youtube" -> launchPackage("com.google.android.youtube.tv") || launchPackage("com.google.android.youtube")
            "netflix" -> launchPackage("com.netflix.ninja") || launchPackage("com.netflix.mediaclient")
            "browser" -> {
                try {
                    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://www.google.com")).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) })
                    true
                } catch (_: Exception) { false }
            }
            "power_sleep" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) acc?.performGlobal(AccessibilityService.GLOBAL_ACTION_LOCK_SCREEN) ?: false else false
            "wake" -> {
                if (acc != null) { acc.wakeScreen(); true } else { wakeScreenFallback(); true }
            }
            else -> false
        }
    }

    private fun dispatchMediaCode(code: Int) {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
        am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractQrFromIntent(intent)
    }

    private fun extractQrFromIntent(intent: Intent?) {
        val uri = intent?.data ?: return
        if (uri.scheme == "wasllink" && uri.host == "connect") {
            val full = uri.toString()
            pendingQrLink = full
            emitNativeEvent(mapOf("type" to "qr_connect", "uri" to full))
        }
    }

    override fun onDestroy() {
        sensorManager?.unregisterListener(this)
        tts?.shutdown()
        mediaPlayer?.release()
        activeSiren?.stop()
        super.onDestroy()
    }

    private fun waslDownloadsDir(): File {
        val base = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        val dir = File(base, "WaslLink")
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    private fun readChunkBase64(path: String, offset: Long, length: Int): String? {
        return try {
            val f = File(path).canonicalFile
            val allowed = listOf(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS),
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC),
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES),
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DCIM),
                cacheDir
            ).mapNotNull { try { it?.canonicalPath } catch (_: Exception) { null } }
            if (!allowed.any { f.path.startsWith(it) } || !f.isFile || !f.exists()) return null
            RandomAccessFile(f, "r").use { raf ->
                if (offset >= raf.length()) return ""
                raf.seek(offset)
                val toRead = minOf(length.toLong(), raf.length() - offset).toInt()
                val buf = ByteArray(toRead)
                val read = raf.read(buf)
                if (read <= 0) "" else Base64.encodeToString(if (read == toRead) buf else buf.copyOf(read), Base64.NO_WRAP)
            }
        } catch (_: Exception) { null }
    }

    private fun beginIncomingStream(id: String, name: String): Boolean {
        return try {
            val dir = waslDownloadsDir().canonicalFile
            val safe = name.substringAfterLast('/').substringAfterLast('\\')
                .replace(Regex("[<>:\"/\\|?*]"), "_").replace("..", "_").trim()
                .ifEmpty { "file_${System.currentTimeMillis()}.bin" }
            val outFile = File(dir, safe).canonicalFile
            if (!outFile.path.startsWith(dir.path)) return false
            incomingStreams[id] = Pair(outFile, FileOutputStream(outFile))
            true
        } catch (_: Exception) { false }
    }

    private fun appendIncomingStream(id: String, b64: String): Boolean {
        return try {
            val pair = incomingStreams[id] ?: return false
            val bytes = Base64.decode(b64, Base64.DEFAULT)
            pair.second.write(bytes)
            true
        } catch (_: Exception) { false }
    }

    private fun finishIncomingStream(id: String): String? {
        val pair = incomingStreams.remove(id) ?: return null
        return try {
            pair.second.flush()
            pair.second.close()
            pair.first.absolutePath
        } catch (_: Exception) { null }
    }

    private fun cancelIncomingStream(id: String) {
        val pair = incomingStreams.remove(id) ?: return
        try {
            pair.second.close()
            if (pair.first.exists()) pair.first.delete()
        } catch (_: Exception) {}
    }

    private fun listWaslReceivedFiles(): List<Map<String, Any>> {
        val dir = waslDownloadsDir()
        val files = dir.listFiles()?.filter { it.isFile }?.sortedByDescending { it.lastModified() } ?: emptyList()
        return files.take(120).map { f ->
            mapOf(
                "name" to f.name,
                "path" to f.absolutePath,
                "size" to f.length(),
                "modifiedMs" to f.lastModified()
            )
        }
    }

    private fun openLocalFileExternal(path: String): Boolean {
        return try {
            val f = File(path)
            if (!f.exists() || !f.isFile) return false
            val ext = f.extension.lowercase()
            val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", f)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(Intent.createChooser(intent, "فتح الملف باستخدام"))
            true
        } catch (_: Exception) { false }
    }

    private fun deleteWaslReceivedFile(path: String): Boolean {
        return try {
            val root = waslDownloadsDir().canonicalPath
            val f = File(path).canonicalFile
            if (!f.path.startsWith(root)) return false
            f.exists() && f.delete()
        } catch (_: Exception) { false }
    }
}
