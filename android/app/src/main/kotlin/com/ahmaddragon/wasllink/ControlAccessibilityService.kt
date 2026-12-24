package com.ahmaddragon.wasllink

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Path
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.view.Display
import android.view.View
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import java.io.ByteArrayOutputStream

class ControlAccessibilityService : AccessibilityService() {

    companion object {
        @Volatile
        var instance: ControlAccessibilityService? = null

        @Volatile
        var currentPackage: String = ""

        @Volatile
        var focusGuardTarget: String? = null

        @Volatile
        var lockGuardEnabled: Boolean = false
    }

    private val handler = Handler(Looper.getMainLooper())

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val pkg = event?.packageName?.toString() ?: return
        if (pkg.isNotEmpty() && pkg != "com.android.systemui") {
            currentPackage = pkg
            val target = focusGuardTarget
            if (target != null && pkg != target && pkg != packageName) {
                handler.postDelayed({
                    try {
                        val launch = packageManager.getLaunchIntentForPackage(target)
                        if (launch != null) {
                            launch.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(launch)
                        }
                    } catch (_: Exception) {}
                }, 400)
            }
        }
    }

    override fun onInterrupt() {}

    override fun onDestroy() {
        super.onDestroy()
        if (instance === this) instance = null
    }

    fun performGlobal(action: Int): Boolean = performGlobalAction(action)

    fun tapNormalized(nx: Float, ny: Float, durationMs: Long = 55L): Boolean {
        val dm = resources.displayMetrics
        val x = (nx.coerceIn(0f, 1f) * dm.widthPixels)
        val y = (ny.coerceIn(0f, 1f) * dm.heightPixels)
        val path = Path().apply { moveTo(x, y) }
        val stroke = GestureDescription.StrokeDescription(path, 0, durationMs)
        return dispatchGesture(GestureDescription.Builder().addStroke(stroke).build(), null, null)
    }

    fun swipeNormalized(x1: Float, y1: Float, x2: Float, y2: Float, durationMs: Long = 260L): Boolean {
        val dm = resources.displayMetrics
        val path = Path().apply {
            moveTo(x1.coerceIn(0f, 1f) * dm.widthPixels, y1.coerceIn(0f, 1f) * dm.heightPixels)
            lineTo(x2.coerceIn(0f, 1f) * dm.widthPixels, y2.coerceIn(0f, 1f) * dm.heightPixels)
        }
        val stroke = GestureDescription.StrokeDescription(path, 0, durationMs.coerceIn(60L, 1800L))
        return dispatchGesture(GestureDescription.Builder().addStroke(stroke).build(), null, null)
    }

    /// مسار لمس سلس متعدد النقاط لسحب دقيق بدون تقطيع
    fun performSmoothPath(points: List<Pair<Float, Float>>, durationMs: Long = 220L): Boolean {
        if (points.size < 2) {
            return if (points.size == 1) tapNormalized(points[0].first, points[0].second) else false
        }
        val dm = resources.displayMetrics
        val path = Path()
        val first = points[0]
        path.moveTo(first.first.coerceIn(0f, 1f) * dm.widthPixels, first.second.coerceIn(0f, 1f) * dm.heightPixels)
        for (i in 1 until points.size) {
            val pt = points[i]
            path.lineTo(pt.first.coerceIn(0f, 1f) * dm.widthPixels, pt.second.coerceIn(0f, 1f) * dm.heightPixels)
        }
        val stroke = GestureDescription.StrokeDescription(path, 0, durationMs.coerceIn(60L, 2500L))
        return dispatchGesture(GestureDescription.Builder().addStroke(stroke).build(), null, null)
    }

    fun inputText(text: String): Boolean {
        val root = rootInActiveWindow ?: return false
        val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return false
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
        }
        return focused.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
    }

    @Suppress("DEPRECATION")
    fun wakeScreen() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            val wl = pm.newWakeLock(
                PowerManager.FULL_WAKE_LOCK or
                    PowerManager.ACQUIRE_CAUSES_WAKEUP or
                    PowerManager.ON_AFTER_RELEASE,
                "WaslLink::RemoteWake"
            )
            wl.acquire(4500L)
        } catch (_: Exception) {}
    }

    /// إيقاظ الهاتف + سحب شاشة القفل + إدخال رمز PIN تلقائياً (يدعم MIUI وأندرويد القياسي)
    fun wakeAndUnlockWithPin(pin: String, onDone: (Boolean) -> Unit) {
        wakeScreen()
        // الخطوة 1: سحب للأعلى لإظهار لوحة الأرقام
        handler.postDelayed({
            swipeNormalized(0.5f, 0.84f, 0.5f, 0.24f, 320L)
        }, 420L)

        // الخطوة 2: إدخال الأرقام بالتتابع
        val digits = pin.filter { it.isDigit() }
        if (digits.isEmpty()) {
            handler.postDelayed({ onDone(true) }, 900L)
            return
        }

        val startDelay = 1150L
        val stepMs = 190L
        digits.forEachIndexed { idx, ch ->
            handler.postDelayed({
                tapKeyguardDigit(ch)
            }, startDelay + idx * stepMs)
        }

        // الخطوة 3: محاولة الضغط على زر التأكيد إن وُجد (بعض الأنظمة تفتح تلقائياً بعد آخر رقم)
        handler.postDelayed({
            tryTapKeyguardEnter()
            onDone(true)
        }, startDelay + digits.length * stepMs + 220L)
    }

    /// إيقاظ الهاتف + سحب شاشة القفل + رسم النمط (Pattern 1..9) تلقائياً
    fun wakeAndUnlockWithPattern(nodes: List<Int>, onDone: (Boolean) -> Unit) {
        wakeScreen()
        handler.postDelayed({
            swipeNormalized(0.5f, 0.84f, 0.5f, 0.24f, 320L)
        }, 420L)

        handler.postDelayed({
            val valid = nodes.filter { it in 1..9 }
            if (valid.size < 2) {
                onDone(false)
                return@postDelayed
            }
            val dm = resources.displayMetrics
            val box = findPatternViewBounds() ?: Rect(
                (dm.widthPixels * 0.14f).toInt(),
                (dm.heightPixels * 0.48f).toInt(),
                (dm.widthPixels * 0.86f).toInt(),
                (dm.heightPixels * 0.84f).toInt()
            )
            val cellW = box.width() / 3f
            val cellH = box.height() / 3f
            val path = Path()
            valid.forEachIndexed { i, n ->
                val idx = n - 1
                val col = idx % 3
                val row = idx / 3
                val cx = box.left + cellW * (col + 0.5f)
                val cy = box.top + cellH * (row + 0.5f)
                if (i == 0) path.moveTo(cx, cy) else path.lineTo(cx, cy)
            }
            val dur = (valid.size * 110L).coerceIn(320L, 1600L)
            val stroke = GestureDescription.StrokeDescription(path, 0, dur)
            val ok = dispatchGesture(GestureDescription.Builder().addStroke(stroke).build(), null, null)
            onDone(ok)
        }, 1200L)
    }

    private fun getAllRoots(): List<AccessibilityNodeInfo> {
        val list = mutableListOf<AccessibilityNodeInfo>()
        try {
            windows?.forEach { w -> w.root?.let { list.add(it) } }
        } catch (_: Exception) {}
        rootInActiveWindow?.let { if (!list.contains(it)) list.add(it) }
        return list
    }

    private fun tapKeyguardDigit(digit: Char): Boolean {
        val dStr = digit.toString()
        val roots = getAllRoots()
        // البحث الذكي في شجرة واجهة القفل بالمعرّف أو النص أو الوصف
        for (root in roots) {
            val byId = root.findAccessibilityNodeInfosByViewId("com.android.systemui:id/key$dStr")
            val candidate = byId.firstOrNull() ?: findDigitNodeRecursive(root, dStr)
            if (candidate != null) {
                if (candidate.isClickable && candidate.performAction(AccessibilityNodeInfo.ACTION_CLICK)) {
                    return true
                }
                val r = Rect()
                candidate.getBoundsInScreen(r)
                if (r.width() > 10 && r.height() > 10) {
                    val dm = resources.displayMetrics
                    return tapNormalized(r.centerX().toFloat() / dm.widthPixels, r.centerY().toFloat() / dm.heightPixels, 55L)
                }
            }
        }
        // شبكة احتياطية معايرة بدقة لشاشة قفل أندرويد / MIUI 12
        val fallback = mapOf(
            '1' to Pair(0.22f, 0.52f), '2' to Pair(0.50f, 0.52f), '3' to Pair(0.78f, 0.52f),
            '4' to Pair(0.22f, 0.63f), '5' to Pair(0.50f, 0.63f), '6' to Pair(0.78f, 0.63f),
            '7' to Pair(0.22f, 0.74f), '8' to Pair(0.50f, 0.74f), '9' to Pair(0.78f, 0.74f),
            '0' to Pair(0.50f, 0.85f)
        )
        val pt = fallback[digit] ?: return false
        return tapNormalized(pt.first, pt.second, 60L)
    }

    private fun tryTapKeyguardEnter() {
        val enterIds = listOf(
            "com.android.systemui:id/key_enter",
            "com.android.systemui:id/ok",
            "com.android.systemui:id/confirm"
        )
        for (root in getAllRoots()) {
            for (id in enterIds) {
                val nodes = root.findAccessibilityNodeInfosByViewId(id)
                val n = nodes.firstOrNull()
                if (n != null) {
                    if (!n.performAction(AccessibilityNodeInfo.ACTION_CLICK)) {
                        val r = Rect()
                        n.getBoundsInScreen(r)
                        if (r.width() > 10) {
                            val dm = resources.displayMetrics
                            tapNormalized(r.centerX().toFloat() / dm.widthPixels, r.centerY().toFloat() / dm.heightPixels)
                        }
                    }
                    return
                }
            }
        }
    }

    private fun findDigitNodeRecursive(node: AccessibilityNodeInfo?, digit: String): AccessibilityNodeInfo? {
        if (node == null) return null
        val t = node.text?.toString()?.trim()
        val cd = node.contentDescription?.toString()?.trim()
        if (t == digit || cd == digit) return node
        for (i in 0 until node.childCount) {
            val found = findDigitNodeRecursive(node.getChild(i), digit)
            if (found != null) return found
        }
        return null
    }

    private fun findPatternViewBounds(): Rect? {
        for (root in getAllRoots()) {
            val found = root.findAccessibilityNodeInfosByViewId("com.android.systemui:id/lockPatternView").firstOrNull()
            if (found != null) {
                val r = Rect()
                found.getBoundsInScreen(r)
                if (r.width() > 100 && r.height() > 100) return r
            }
        }
        return null
    }


    /// تنقل حقيقي لأجهزة Android TV / Google TV عبر Focus Traversal (وليس سحب اللمس)
    fun tvNavigate(dir: String): Boolean {
        val roots = getAllRoots()
        if (roots.isEmpty()) return false

        val current = roots.firstNotNullOfOrNull { r ->
            r.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
                ?: r.findFocus(AccessibilityNodeInfo.FOCUS_ACCESSIBILITY)
        }

        if (dir == "ok") {
            if (current != null) {
                if (current.performAction(AccessibilityNodeInfo.ACTION_CLICK)) return true
                var p = current.parent
                while (p != null) {
                    if (p.isClickable && p.performAction(AccessibilityNodeInfo.ACTION_CLICK)) return true
                    p = p.parent
                }
                val r = Rect()
                current.getBoundsInScreen(r)
                if (r.width() > 4 && r.height() > 4) {
                    val dm = resources.displayMetrics
                    return tapNormalized(r.centerX().toFloat() / dm.widthPixels, r.centerY().toFloat() / dm.heightPixels, 60L)
                }
            }
            return tapNormalized(0.5f, 0.5f, 60L)
        }

        val focusDir = when (dir) {
            "up" -> View.FOCUS_UP
            "down" -> View.FOCUS_DOWN
            "left" -> View.FOCUS_LEFT
            "right" -> View.FOCUS_RIGHT
            else -> return false
        }

        // 1. محاولة Android focusSearch المباشرة
        val direct = current?.focusSearch(focusDir)
        if (direct != null && focusNode(direct)) return true

        // 2. البحث الهندسي الذكي عن أقرب عنصر قابل للتركيز في الاتجاه المطلوب
        val candidates = mutableListOf<AccessibilityNodeInfo>()
        for (root in roots) {
            collectFocusableNodes(root, candidates, 0)
        }
        if (candidates.isEmpty()) {
            return fallbackTvScrollOrSwipe(dir, roots)
        }

        if (current == null) {
            return focusNode(candidates.first())
        }

        val curRect = Rect()
        current.getBoundsInScreen(curRect)
        val cx = curRect.centerX()
        val cy = curRect.centerY()

        var best: AccessibilityNodeInfo? = null
        var bestScore = Long.MAX_VALUE
        val r = Rect()
        for (node in candidates) {
            if (node == current) continue
            node.getBoundsInScreen(r)
            if (r.width() < 8 || r.height() < 8) continue
            val nx = r.centerX()
            val ny = r.centerY()
            val dx = nx - cx
            val dy = ny - cy
            val valid = when (dir) {
                "up" -> dy < -12
                "down" -> dy > 12
                "left" -> dx < -12
                "right" -> dx > 12
                else -> false
            }
            if (!valid) continue
            val primary = if (dir == "up" || dir == "down") kotlin.math.abs(dy).toLong() else kotlin.math.abs(dx).toLong()
            val ortho = if (dir == "up" || dir == "down") kotlin.math.abs(dx).toLong() else kotlin.math.abs(dy).toLong()
            val score = primary * primary + (ortho * ortho * 4L)
            if (score < bestScore) {
                bestScore = score
                best = node
            }
        }
        if (best != null && focusNode(best)) return true
        return fallbackTvScrollOrSwipe(dir, roots)
    }

    private fun focusNode(node: AccessibilityNodeInfo): Boolean {
        val f1 = node.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
        val f2 = node.performAction(AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS)
        return f1 || f2
    }

    private fun collectFocusableNodes(node: AccessibilityNodeInfo?, out: MutableList<AccessibilityNodeInfo>, depth: Int) {
        if (node == null || depth > 14 || out.size > 160) return
        if (node.isVisibleToUser && (node.isFocusable || node.isClickable)) {
            out.add(node)
        }
        for (i in 0 until node.childCount) {
            collectFocusableNodes(node.getChild(i), out, depth + 1)
        }
    }

    private fun fallbackTvScrollOrSwipe(dir: String, roots: List<AccessibilityNodeInfo>): Boolean {
        val scrollAct = if (dir == "down" || dir == "right") {
            AccessibilityNodeInfo.ACTION_SCROLL_FORWARD
        } else {
            AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD
        }
        for (root in roots) {
            if (tryScrollRecursive(root, scrollAct, 0)) return true
        }
        return when (dir) {
            "up" -> swipeNormalized(0.5f, 0.35f, 0.5f, 0.70f, 180L)
            "down" -> swipeNormalized(0.5f, 0.70f, 0.5f, 0.35f, 180L)
            "left" -> swipeNormalized(0.35f, 0.5f, 0.70f, 0.5f, 180L)
            "right" -> swipeNormalized(0.70f, 0.5f, 0.35f, 0.5f, 180L)
            else -> false
        }
    }

    private fun tryScrollRecursive(node: AccessibilityNodeInfo?, action: Int, depth: Int): Boolean {
        if (node == null || depth > 10) return false
        if (node.isScrollable && node.performAction(action)) return true
        for (i in 0 until node.childCount) {
            if (tryScrollRecursive(node.getChild(i), action, depth + 1)) return true
        }
        return false
    }

    fun takeSilentScreenshot(callback: (ByteArray?) -> Unit) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                takeScreenshot(
                    Display.DEFAULT_DISPLAY,
                    mainExecutor,
                    object : TakeScreenshotCallback {
                        override fun onSuccess(result: ScreenshotResult) {
                            try {
                                val hw = Bitmap.wrapHardwareBuffer(result.hardwareBuffer, result.colorSpace)
                                result.hardwareBuffer.close()
                                if (hw == null) { callback(null); return }
                                val sw = hw.copy(Bitmap.Config.ARGB_8888, false)
                                hw.recycle()
                                val scale = minOf(1f, 720f / sw.width.toFloat())
                                val outBmp = if (scale < 1f) {
                                    Bitmap.createScaledBitmap(sw, (sw.width * scale).toInt(), (sw.height * scale).toInt(), true)
                                } else sw
                                val baos = ByteArrayOutputStream()
                                outBmp.compress(Bitmap.CompressFormat.JPEG, 60, baos)
                                if (outBmp !== sw) outBmp.recycle()
                                sw.recycle()
                                callback(baos.toByteArray())
                            } catch (_: Exception) {
                                callback(null)
                            }
                        }
                        override fun onFailure(errorCode: Int) { callback(null) }
                    }
                )
            } catch (_: Exception) { callback(null) }
        } else {
            callback(null)
        }
    }
}
