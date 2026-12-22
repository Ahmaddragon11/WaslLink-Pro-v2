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
        private const val CHANNEL_ID = "wasllink_capture_channel"

        @Volatile
        var instance: ScreenCaptureService? = null

        @Volatile
        var frameSink: EventChannel.EventSink? = null

        val isRunning: Boolean
            get() = instance != null
    }

    private var projection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var imageReader: ImageReader? = null
    private var bgThread: HandlerThread? = null
    private var bgHandler: Handler? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private var capWidth = 540
    private var capHeight = 1120
    private var maxTargetWidth = 540
    private var streaming = false
    private var minFrameIntervalMs = 166L
    private var streamQuality = 48
    private var lastSentTimeMs = 0L

    @Volatile
    private var lastFrameCache: ByteArray? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(
                CHANNEL_ID,
                "وصل لينك إنفينيتي — مشاركة الشاشة",
                NotificationManager.IMPORTANCE_LOW
            )
            getSystemService(NotificationManager::class.java).createNotificationChannel(ch)
        }
        val notif: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("وصل لينك إنفينيتي جاهز للعرض")
            .setContentText("اللقطة الصامتة والبث التفاعلي قيد الاستعداد")
            .setSmallIcon(android.R.drawable.ic_menu_camera)
            .setSilent(true)
            .build()

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(701, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
            } else {
                startForeground(701, notif)
            }
        } catch (_: Exception) {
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
            setupProjection(code, data)
            instance = this
        }
        return START_NOT_STICKY
    }

    private fun setupProjection(resultCode: Int, data: Intent) {
        teardownProjection()
        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val mp = mpm.getMediaProjection(resultCode, data) ?: return
        projection = mp

        bgThread = HandlerThread("WaslCaptureThread").apply { start() }
        bgHandler = Handler(bgThread!!.looper)

        // مطلوب إلزامياً في أندرويد 14+ قبل createVirtualDisplay
        mp.registerCallback(object : MediaProjection.Callback() {
            override fun onStop() {
                teardownProjection()
                stopSelf()
            }
        }, bgHandler)

        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val dm = DisplayMetrics()
        @Suppress("DEPRECATION")
        wm.defaultDisplay.getRealMetrics(dm)

        val scale = if (dm.widthPixels > maxTargetWidth) maxTargetWidth.toDouble() / dm.widthPixels else 1.0
        capWidth = (dm.widthPixels * scale).toInt().coerceAtLeast(320)
        capHeight = (dm.heightPixels * scale).toInt().coerceAtLeast(480)

        imageReader = ImageReader.newInstance(capWidth, capHeight, PixelFormat.RGBA_8888, 2)
        imageReader!!.setOnImageAvailableListener({ reader ->
            val now = System.currentTimeMillis()
            val shouldSendLive = streaming && (now - lastSentTimeMs >= minFrameIntervalMs)
            val shouldCache = lastFrameCache == null || (now - lastSentTimeMs >= 350)
            if (!shouldSendLive && !shouldCache) {
                reader.acquireLatestImage()?.close()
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
            dm.densityDpi,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            imageReader!!.surface,
            null,
            bgHandler
        )
    }

    private fun emitFrame(jpg: ByteArray) {
        mainHandler.post {
            try {
                frameSink?.success(jpg)
            } catch (_: Exception) {}
        }
    }

    private fun extractJpeg(reader: ImageReader, quality: Int): ByteArray? {
        val image = reader.acquireLatestImage() ?: return null
        try {
            val plane = image.planes[0]
            val rowPadding = plane.rowStride - plane.pixelStride * capWidth
            val rawBmp = Bitmap.createBitmap(
                capWidth + rowPadding / plane.pixelStride,
                capHeight,
                Bitmap.Config.ARGB_8888
            )
            rawBmp.copyPixelsFromBuffer(plane.buffer)
            val cropped = Bitmap.createBitmap(rawBmp, 0, 0, capWidth, capHeight)
            rawBmp.recycle()
            val out = ByteArrayOutputStream()
            cropped.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(20, 85), out)
            cropped.recycle()
            return out.toByteArray()
        } catch (_: Exception) {
            return null
        } finally {
            image.close()
        }
    }

    fun updateConfig(fps: Int, quality: Int, maxWidth: Int) {
        minFrameIntervalMs = 1000L / fps.coerceIn(1, 15)
        streamQuality = quality.coerceIn(20, 85)
        maxTargetWidth = maxWidth.coerceIn(320, 1080)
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

    fun startStream(fps: Int = 5, quality: Int = 48, maxWidth: Int = 540) {
        updateConfig(fps, quality, maxWidth)
        streaming = true
        lastFrameCache?.let { emitFrame(it) }
    }

    fun stopStream() {
        streaming = false
    }

    private fun teardownProjection() {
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
    }

    override fun onDestroy() {
        teardownProjection()
        if (instance === this) instance = null
        super.onDestroy()
    }
}
