package com.ahmaddragon.wasllink

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.util.DisplayMetrics
import android.view.WindowManager
import androidx.core.app.NotificationCompat
import io.flutter.plugin.common.EventChannel
import java.io.ByteArrayOutputStream

class ScreenCaptureService : Service() {
    companion object {
        const val EXTRA_RESULT_CODE = "resultCode"
        const val EXTRA_RESULT_DATA = "data"
        private const val CHANNEL_ID = "wasllink_capture_channel_v6"

        @Volatile
        var instance: ScreenCaptureService? = null

        @Volatile
        var frameSink: EventChannel.EventSink? = null

        @Volatile
        var onStateChanged: ((Boolean, String?) -> Unit)? = null

        val isRunning: Boolean
            get() = instance?.projection != null
    }

    @Volatile
    private var projection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var imageReader: ImageReader? = null
    private var bgThread: HandlerThread? = null
    private var bgHandler: Handler? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private var capWidth = 540
    private var capHeight = 960
    private var maxTargetWidth = 540
    @Volatile
    private var streaming = false
    private var minFrameIntervalMs = 180L
    private var streamQuality = 46
    private var lastSentTimeMs = 0L

    @Volatile
    private var lastFrameCache: ByteArray? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(
                CHANNEL_ID,
                "وصل لينك — بث الشاشة",
                NotificationManager.IMPORTANCE_LOW
            )
            getSystemService(NotificationManager::class.java).createNotificationChannel(ch)
        }
        val notif: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("وصل لينك: مشاركة الشاشة نشطة")
            .setContentText("جاهز لإرسال اللقطة الصامتة والبث المباشر")
            .setSmallIcon(android.R.drawable.ic_menu_camera)
            .setOngoing(true)
            .setSilent(true)
            .build()

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(701, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
            } else {
                startForeground(701, notif)
            }
        } catch (e: Exception) {
            onStateChanged?.invoke(false, "foreground_failed: ${e.message}")
            stopSelf()
            return START_NOT_STICKY
        }

        val code = intent?.getIntExtra(EXTRA_RESULT_CODE, -1) ?: -1
        val data: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent?.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent?.getParcelableExtra(EXTRA_RESULT_DATA)
        }

        if (code != -1 && data != null) {
            try {
                val ok = setupProjection(code, data)
                if (ok) {
                    instance = this
                    notifyState(true, null)
                } else {
                    notifyState(false, "projection_null")
                    stopSelf()
                }
            } catch (e: Exception) {
                notifyState(false, e.message ?: "projection_error")
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    private fun notifyState(active: Boolean, err: String?) {
        mainHandler.post {
            onStateChanged?.invoke(active, err)
            MainActivity.emitNativeEvent(
                mapOf(
                    "type" to "screen_capture_state",
                    "active" to active,
                    "error" to (err ?: "")
                )
            )
        }
    }

    private fun setupProjection(resultCode: Int, data: Intent): Boolean {
        teardownProjection(notify = false)
        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val mp = mpm.getMediaProjection(resultCode, data) ?: return false
        projection = mp

        bgThread = HandlerThread("WaslCaptureThread").apply { start() }
        bgHandler = Handler(bgThread!!.looper)

        mp.registerCallback(object : MediaProjection.Callback() {
            override fun onStop() {
                teardownProjection(notify = true)
                stopSelf()
            }
        }, bgHandler)

        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val dm = DisplayMetrics()
        @Suppress("DEPRECATION")
        wm.defaultDisplay.getRealMetrics(dm)

        val wPx = dm.widthPixels.coerceAtLeast(320)
        val hPx = dm.heightPixels.coerceAtLeast(320)
        val scale = if (wPx > maxTargetWidth) maxTargetWidth.toDouble() / wPx else 1.0
        // ضمان أبعاد زوجية لمحرك MediaProjection على شاشات الهواتف والتلفاز
        capWidth = ((wPx * scale).toInt() / 2) * 2
        capHeight = ((hPx * scale).toInt() / 2) * 2
        if (capWidth < 320) capWidth = 320
        if (capHeight < 240) capHeight = 240

        imageReader = ImageReader.newInstance(capWidth, capHeight, PixelFormat.RGBA_8888, 3)
        imageReader!!.setOnImageAvailableListener({ reader ->
            val now = System.currentTimeMillis()
            val shouldSendLive = streaming && (now - lastSentTimeMs >= minFrameIntervalMs)
            val shouldCache = lastFrameCache == null || (now - lastSentTimeMs >= 320)
            if (!shouldSendLive && !shouldCache) {
                try { reader.acquireLatestImage()?.close() } catch (_: Exception) {}
                return@setOnImageAvailableListener
            }
            val jpg = extractJpeg(reader, streamQuality)
            if (jpg != null) {
                lastFrameCache = jpg
                if (shouldSendLive) {
                    lastSentTimeMs = now
                    emitFrame(jpg)
                }
            }
        }, bgHandler)

        virtualDisplay = mp.createVirtualDisplay(
            "WaslLinkVirtualDisplay",
            capWidth,
            capHeight,
            dm.densityDpi.coerceAtLeast(120),
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            imageReader!!.surface,
            null,
            bgHandler
        )
        return virtualDisplay != null
    }

    private fun emitFrame(jpg: ByteArray) {
        mainHandler.post {
            try {
                frameSink?.success(jpg)
            } catch (_: Exception) {}
        }
    }

    private fun extractJpeg(reader: ImageReader, quality: Int): ByteArray? {
        val image = try { reader.acquireLatestImage() } catch (_: Exception) { null } ?: return null
        try {
            val plane = image.planes[0]
            val pixelStride = plane.pixelStride.coerceAtLeast(1)
            val rowPadding = plane.rowStride - pixelStride * capWidth
            val bmpWidth = capWidth + (rowPadding / pixelStride).coerceAtLeast(0)
            val rawBmp = Bitmap.createBitmap(bmpWidth, capHeight, Bitmap.Config.ARGB_8888)
            rawBmp.copyPixelsFromBuffer(plane.buffer)
            val cropped = if (bmpWidth != capWidth) {
                Bitmap.createBitmap(rawBmp, 0, 0, capWidth, capHeight).also { rawBmp.recycle() }
            } else {
                rawBmp
            }
            val out = ByteArrayOutputStream()
            cropped.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(22, 82), out)
            cropped.recycle()
            return out.toByteArray()
        } catch (_: Exception) {
            return null
        } finally {
            try { image.close() } catch (_: Exception) {}
        }
    }

    fun updateConfig(fps: Int, quality: Int, maxWidth: Int) {
        minFrameIntervalMs = 1000L / fps.coerceIn(1, 15)
        streamQuality = quality.coerceIn(22, 82)
        maxTargetWidth = maxWidth.coerceIn(320, 960)
    }

    fun captureSingleFrame(quality: Int = 55): ByteArray? {
        val reader = imageReader
        if (reader != null) {
            val fresh = extractJpeg(reader, quality)
            if (fresh != null) {
                lastFrameCache = fresh
                return fresh
            }
        }
        return lastFrameCache
    }

    fun startStream(fps: Int = 5, quality: Int = 46, maxWidth: Int = 540): Boolean {
        if (projection == null) return false
        updateConfig(fps, quality, maxWidth)
        streaming = true
        lastFrameCache?.let { emitFrame(it) }
        return true
    }

    fun stopStream() {
        streaming = false
    }

    private fun teardownProjection(notify: Boolean) {
        stopStream()
        try { virtualDisplay?.release() } catch (_: Exception) {}
        virtualDisplay = null
        try { imageReader?.close() } catch (_: Exception) {}
        imageReader = null
        try { projection?.stop() } catch (_: Exception) {}
        projection = null
        try { bgThread?.quitSafely() } catch (_: Exception) {}
        bgThread = null
        bgHandler = null
        if (notify) notifyState(false, null)
    }

    override fun onDestroy() {
        val wasActive = projection != null
        teardownProjection(notify = wasActive)
        if (instance === this) instance = null
        super.onDestroy()
    }
}
