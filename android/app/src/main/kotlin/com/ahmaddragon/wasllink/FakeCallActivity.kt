package com.ahmaddragon.wasllink

import android.app.Activity
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.Bundle
import android.os.VibrationEffect
import android.os.Vibrator
import android.view.Gravity
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

class FakeCallActivity : Activity() {
    private var ringtone: Ringtone? = null
    private var vibrator: Vibrator? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val caller = intent.getStringExtra("caller") ?: "أحمد"
        val subtitle = intent.getStringExtra("subtitle") ?: "مكالمة واردة..."

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(48, 180, 48, 120)
            background = GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(Color.parseColor("#08142C"), Color.parseColor("#040711"))
            )
        }
        val statusTxt = TextView(this).apply {
            text = subtitle
            textSize = 18f
            setTextColor(Color.parseColor("#38BDF8"))
            gravity = Gravity.CENTER
        }
        val nameTxt = TextView(this).apply {
            text = caller
            textSize = 36f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            setPadding(0, 28, 0, 20)
        }
        val spacer = LinearLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f)
        }
        val btnRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }
        val answerBtn = Button(this).apply {
            text = "رد"
            textSize = 18f
            setTextColor(Color.WHITE)
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(Color.parseColor("#10B981")) }
            layoutParams = LinearLayout.LayoutParams(210, 210).apply { marginEnd = 80 }
            setOnClickListener { stopAlert(); statusTxt.text = "متصل... (اضغط إنهاء)" }
        }
        val declineBtn = Button(this).apply {
            text = "إنهاء"
            textSize = 18f
            setTextColor(Color.WHITE)
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(Color.parseColor("#EF4444")) }
            layoutParams = LinearLayout.LayoutParams(210, 210)
            setOnClickListener { stopAlert(); finish() }
        }
        btnRow.addView(answerBtn)
        btnRow.addView(declineBtn)
        root.addView(statusTxt)
        root.addView(nameTxt)
        root.addView(spacer)
        root.addView(btnRow)
        setContentView(root)
        startAlert()
    }

    private fun startAlert() {
        try {
            ringtone = RingtoneManager.getRingtone(applicationContext, RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE))
            ringtone?.play()
        } catch (_: Exception) {}
        try {
            @Suppress("DEPRECATION")
            vibrator = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            val pattern = longArrayOf(0, 700, 500)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator?.vibrate(VibrationEffect.createWaveform(pattern, 0))
            } else {
                @Suppress("DEPRECATION")
                vibrator?.vibrate(pattern, 0)
            }
        } catch (_: Exception) {}
    }

    private fun stopAlert() {
        try { ringtone?.stop() } catch (_: Exception) {}
        try { vibrator?.cancel() } catch (_: Exception) {}
    }

    override fun onDestroy() { stopAlert(); super.onDestroy() }
}
