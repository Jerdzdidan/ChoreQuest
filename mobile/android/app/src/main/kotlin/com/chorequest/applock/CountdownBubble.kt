package com.chorequest.applock

import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.TextUtils
import android.util.Log
import android.util.TypedValue
import android.view.Display
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max

/**
 * The countdown drawn over a locked app while a child spends earned minutes
 * on it: the app's name and a large time left, in a small pill a child can
 * drag out of the way. Touches outside the pill go to the app beneath.
 *
 * It only shows the end time the watcher hands it, the same one its
 * notification counts down to. It never buys, banks or adds a minute
 * (rule 9); the watcher removes it when the minutes end, the child leaves
 * the app, or App Lock stops.
 *
 * [show] and [hide] may be called from any thread; the view lives on the
 * main thread. Needs Display over other apps, which App Lock asks for when
 * it is turned on: without it, nothing is drawn and the notification is the
 * only countdown.
 */
class CountdownBubble(private val context: Context) {
    private val main = Handler(Looper.getMainLooper())

    // Touched on the main thread only.
    private var view: LinearLayout? = null
    private var params: WindowManager.LayoutParams? = null
    private var appName: TextView? = null
    private var timeLeft: TextView? = null
    private var endsAt = 0L
    private var shownText: String? = null
    private var lastMinute: Boolean? = null
    private var closed = false

    /** Where the child last dragged it, kept while App Lock runs. */
    private var x = -1
    private var y = -1

    private val windowContext: Context by lazy {
        // A window context, so Android knows the service's non-visual
        // context draws an overlay (Android 11 on).
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return@lazy context
        try {
            val display = context.getSystemService(DisplayManager::class.java)?.getDisplay(Display.DEFAULT_DISPLAY)
                ?: return@lazy context
            context.createDisplayContext(display).createWindowContext(overlayType(), null)
        } catch (e: Exception) {
            Log.w(TAG, "App Lock drew its countdown without a window context", e)
            context
        }
    }
    private val windows by lazy { windowContext.getSystemService(WindowManager::class.java) }

    private val tick = object : Runnable {
        override fun run() {
            if (view == null) return
            render()
            main.postDelayed(this, TICK_MS)
        }
    }

    /** Shows the countdown to [endsAt] over [label], or moves the one shown to it. */
    fun show(label: String, endsAt: Long) = onMain {
        if (closed) return@onMain
        this.endsAt = endsAt
        if (view == null && !add()) return@onMain
        appName?.text = label
        main.removeCallbacks(tick)
        tick.run()
    }

    fun hide() = onMain { remove() }

    /** App Lock stopped: removed, and never shown again by this object. */
    fun close() = onMain {
        closed = true
        remove()
    }

    private fun add(): Boolean {
        if (!Settings.canDrawOverlays(context)) return false
        val wm = windows ?: return false
        val pill = build()
        val layout = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            overlayType(),
            // Never takes the keyboard or the back button, and touches
            // outside the pill reach the app beneath.
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            x = if (this@CountdownBubble.x >= 0) this@CountdownBubble.x else dp(12)
            y = if (this@CountdownBubble.y >= 0) this@CountdownBubble.y else dp(56)
        }
        return try {
            wm.addView(pill, layout)
            view = pill
            params = layout
            true
        } catch (e: Exception) {
            // Refused, such as when the permission was taken away a moment
            // ago: the notification still counts down.
            Log.w(TAG, "App Lock could not draw its countdown", e)
            false
        }
    }

    private fun remove() {
        main.removeCallbacks(tick)
        val shown = view ?: return
        view = null
        params = null
        appName = null
        timeLeft = null
        shownText = null
        lastMinute = null
        try {
            windows?.removeViewImmediate(shown)
        } catch (e: Exception) {
            Log.w(TAG, "App Lock could not remove its countdown", e)
        }
    }

    private fun render() {
        val left = max(0L, endsAt - System.currentTimeMillis())
        // Rounded up, as a countdown clock does: it reads 0:00 only at the end.
        val seconds = (left + 999) / 1000
        val text = if (seconds >= 3600) {
            String.format(Locale.ROOT, "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        } else {
            String.format(Locale.ROOT, "%02d:%02d", seconds / 60, seconds % 60)
        }
        if (text != shownText) {
            shownText = text
            timeLeft?.text = text
        }
        val last = seconds <= 60
        if (last != lastMinute) {
            lastMinute = last
            (view?.background as? GradientDrawable)?.setColor(if (last) LAST_MINUTE else BACKGROUND)
        }
    }

    private fun build(): LinearLayout {
        val pill = LinearLayout(windowContext).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(18), dp(8), dp(18), dp(10))
            background = GradientDrawable().apply {
                cornerRadius = dp(40).toFloat()
                setColor(BACKGROUND)
                setStroke(dp(2), Color.WHITE)
            }
            elevation = dp(6).toFloat()
        }
        val name = TextView(windowContext).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            typeface = Typeface.DEFAULT_BOLD
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            maxWidth = dp(150)
        }
        val time = TextView(windowContext).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 34f)
            typeface = Typeface.DEFAULT_BOLD
            // Digits of one width, so the pill does not jiggle each second.
            fontFeatureSettings = "tnum"
            includeFontPadding = false
        }
        pill.addView(name)
        pill.addView(time)
        pill.setOnTouchListener(Drag())
        appName = name
        timeLeft = time
        return pill
    }

    /** Moves the pill with the child's finger. Anchored top-right, so x counts from the right edge. */
    private inner class Drag : View.OnTouchListener {
        private val slop = ViewConfiguration.get(windowContext).scaledTouchSlop
        private var startX = 0
        private var startY = 0
        private var downX = 0f
        private var downY = 0f
        private var moved = false

        override fun onTouch(v: View, event: MotionEvent): Boolean {
            val layout = params ?: return false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    startX = layout.x
                    startY = layout.y
                    downX = event.rawX
                    downY = event.rawY
                    moved = false
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downX
                    val dy = event.rawY - downY
                    if (!moved && abs(dx) < slop && abs(dy) < slop) return true
                    moved = true
                    layout.x = max(0, startX - dx.toInt())
                    layout.y = max(0, startY + dy.toInt())
                    x = layout.x
                    y = layout.y
                    try {
                        windows?.updateViewLayout(v, layout)
                    } catch (_: Exception) {
                        // Removed under the finger: nothing to move.
                    }
                }
                MotionEvent.ACTION_UP -> if (!moved) v.performClick()
            }
            return true
        }
    }

    private fun onMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) block() else main.post(block)
    }

    private fun dp(value: Int): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value.toFloat(),
        context.resources.displayMetrics,
    ).toInt()

    companion object {
        private const val TAG = "ChoreQuestAppLock"
        private const val TICK_MS = 250L

        /** Near-black under white: high contrast over any app. */
        private val BACKGROUND = Color.rgb(0x12, 0x12, 0x14)

        /** Deep red for the last minute, still white text on it. */
        private val LAST_MINUTE = Color.rgb(0xB3, 0x26, 0x1E)

        @Suppress("DEPRECATION")
        private fun overlayType(): Int =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            } else {
                WindowManager.LayoutParams.TYPE_PHONE
            }
    }
}
