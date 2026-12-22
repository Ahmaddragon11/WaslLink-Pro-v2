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
import android.util.DisplayMetrics
import android.view.WindowManager
import androidx.core.app.NotificationCompat
import java.io.ByteArrayOutputStream

class ScreenCaptureService : Service() {

    companion object {
        const val EXTRA_RESULT_CODE = "result_code"
        const val EXTRA_RESULT_DATA = "result_data"
        private const val CHANNEL_ID = "wasllink_capture_channel"

        @Volatile
        var instance: ScreenCaptureService? = null
        @Volatile
        var onLiveFrame: ((ByteArray) -> Unit)? = null
    }

    private var projection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var imageReader: ImageReader? = null
    private var bgThread: HandlerThread? = null
    private var bgHandler: Handler? = null

    private var capWidth = 540
    private var capHeight = 1120
    private var streaming = false
    private var streamIntervalMs = 180L
    private var streamQuality = 45

    @Volatile
    private var lastFrameCache: ByteArray? = null

    private val streamRunnable = object : Runnable {
        override fun run() {
            if (!streaming) return
            val jpg = captureSingleFrame(streamQuality, allowCache = false)
            if (jpg != null) {
                onLiveFrame?.invoke(jpg)
            }
            bgHandler?.postDelayed(this, streamIntervalMs)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForegroundNotification()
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
        return START_STICKY
    }

    private fun startForegroundNotification() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(
                CHANNEL_ID,
                "وصل لينك برو — مشاركة الشاشة المحلية",
                NotificationManager.IMPORTANCE_LOW
            )
            val nm = getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(ch)
        }
        val notif: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("وصل لينك برو متصل محلياً")
            .setContentText("جاهز للقطة الصامتة أو البث التفاعلي")
            .setSmallIcon(android.R.drawable.ic_menu_camera)
            .setSilent(true)
            .build()

        // إصلاح التوافق مع أندرويد 10 حتى أندرويد 14+
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(701, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        } else {
            startForeground(701, notif)
        }
    }

    private fun setupProjection(resultCode: Int, data: Intent) {
        teardownProjection()
        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        projection = mpm.getMediaProjection(resultCode, data)

        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val dm = DisplayMetrics()
        @Suppress("DEPRECATION")
        wm.defaultDisplay.getRealMetrics(dm)

        val scale = if (dm.widthPixels > 540) 540.0 / dm.widthPixels else 1.0
        capWidth = (dm.widthPixels * scale).toInt().coerceAtLeast(320)
        capHeight = (dm.heightPixels * scale).toInt().coerceAtLeast(480)

        bgThread = HandlerThread("WaslCaptureThread").apply { start() }
        bgHandler = Handler(bgThread!!.looper)

        imageReader = ImageReader.newInstance(capWidth, capHeight, PixelFormat.RGBA_8888, 2)
        virtualDisplay = projection?.createVirtualDisplay(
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

    /// التقاط إطار صامت مع كاش ذكي (يمنع رجوع قيمة فارغة عند ثبات الشاشة)
    fun captureSingleFrame(quality: Int, allowCache: Boolean = true): ByteArray? {
        val reader = imageReader ?: return if (allowCache) lastFrameCache else null
        val image = reader.acquireLatestImage()
        if (image == null) {
            return if (allowCache) lastFrameCache else null
        }
        try {
            val plane = image.planes[0]
            val buffer = plane.buffer
            val pixelStride = plane.pixelStride
            val rowStride = plane.rowStride
            val rowPadding = rowStride - pixelStride * capWidth

            val rawBmp = Bitmap.createBitmap(
                capWidth + rowPadding / pixelStride,
                capHeight,
                Bitmap.Config.ARGB_8888
            )
            rawBmp.copyPixelsFromBuffer(buffer)
            val cropped = Bitmap.createBitmap(rawBmp, 0, 0, capWidth, capHeight)
            rawBmp.recycle()

            val out = ByteArrayOutputStream()
            cropped.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(20, 85), out)
            cropped.recycle()
            val bytes = out.toByteArray()
            lastFrameCache = bytes
            return bytes
        } catch (_: Exception) {
            return if (allowCache) lastFrameCache else null
        } finally {
            image.close()
        }
    }

    fun startStreaming(fps: Int, quality: Int) {
        streamIntervalMs = (1000L / fps.coerceIn(1, 15))
        streamQuality = quality.coerceIn(20, 85)
        if (!streaming) {
            streaming = true
            bgHandler?.post(streamRunnable)
        }
    }

    fun stopStreaming() {
        streaming = false
        bgHandler?.removeCallbacks(streamRunnable)
    }

    private fun teardownProjection() {
        stopStreaming()
        virtualDisplay?.release()
        virtualDisplay = null
        imageReader?.close()
        imageReader = null
        projection?.stop()
        projection = null
        bgThread?.quitSafely()
        bgThread = null
        bgHandler = null
    }

    override fun onDestroy() {
        teardownProjection()
        if (instance === this) instance = null
        super.onDestroy()
    }
}
