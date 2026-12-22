package com.ahmaddragon.wasllink

import android.app.Activity
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.media.RingtoneManager
import android.os.Build
import android.os.Bundle
import android.os.VibrationEffect
import android.os.Vibrator
import android.view.Gravity
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/// لافتة رسالة كاملة الشاشة مع زر "حسناً / فهمت" يُرسل تأكيد قراءة فوري للكمبيوتر
class FullScreenBannerActivity : Activity() {

    companion object {
        @Volatile
        var onAcknowledged: ((String) -> Unit)? = null
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val title = intent.getStringExtra("title") ?: "رسالة مهمة من الكمبيوتر"
        val body = intent.getStringExtra("body") ?: ""
        val withSound = intent.getBooleanExtra("sound", true)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(64, 96, 64, 96)
            background = GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(Color.parseColor("#0B1B3B"), Color.parseColor("#040711"))
            )
        }

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(52, 64, 52, 56)
            background = GradientDrawable().apply {
                cornerRadius = 48f
                setColor(Color.parseColor("#E6101B36"))
                setStroke(3, Color.parseColor("#38BDF8"))
            }
        }

        val titleView = TextView(this).apply {
            text = title
            textSize = 24f
            setTextColor(Color.parseColor("#38BDF8"))
            gravity = Gravity.CENTER
        }

        val bodyView = TextView(this).apply {
            text = body
            textSize = 22f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            setPadding(0, 36, 0, 48)
        }

        val ackBtn = Button(this).apply {
            text = "حسناً • تم استلام الرسالة ✓"
            textSize = 18f
            setTextColor(Color.parseColor("#040711"))
            setPadding(54, 28, 54, 28)
            background = GradientDrawable().apply {
                cornerRadius = 36f
                setColor(Color.parseColor("#34D399"))
            }
            setOnClickListener {
                onAcknowledged?.invoke(title)
                finish()
            }
        }

        card.addView(titleView)
        card.addView(bodyView)
        card.addView(ackBtn)
        root.addView(card)
        setContentView(root)

        if (withSound) {
            try {
                val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                RingtoneManager.getRingtone(applicationContext, uri)?.play()
            } catch (_: Exception) {}
            try {
                @Suppress("DEPRECATION")
                val v = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    v.vibrate(VibrationEffect.createOneShot(450, VibrationEffect.DEFAULT_AMPLITUDE))
                } else {
                    @Suppress("DEPRECATION")
                    v.vibrate(450)
                }
            } catch (_: Exception) {}
        }
    }
}
