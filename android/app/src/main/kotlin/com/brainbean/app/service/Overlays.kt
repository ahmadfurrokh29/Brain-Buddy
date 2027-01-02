package com.brainbean.app.service

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ObjectAnimator
import android.animation.PropertyValuesHolder
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.animation.AccelerateInterpolator
import android.view.animation.DecelerateInterpolator
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import com.brainbean.app.core.Config
import com.brainbean.app.core.Mood

/**
 * Pop-ups drawn over the reel apps. They use the accessibility overlay window type,
 * so no extra "draw over other apps" permission is needed.
 */
class Overlays(private val ctx: Context) {
    private val wm = ctx.getSystemService(WindowManager::class.java)
    private val main = Handler(Looper.getMainLooper())

    private var counter: LinearLayout? = null
    private var counterBrain: BrainView? = null
    private var counterNumber: FrameLayout? = null
    private var counterParams: WindowManager.LayoutParams? = null
    private var lastWatched = -1
    private val closeMouth = Runnable { counterBrain?.closeMouth() }
    private val config = Config(ctx)
    private var counterHidden = false
    /** Auto-hide: fades the counter out and lets touches pass through to the reel underneath. */
    private val fadeCounter = Runnable {
        val view = counter ?: return@Runnable
        view.animate().alpha(0f).setDuration(400).withEndAction { setCounterTouchable(false) }.start()
        counterHidden = true
    }
    private val positions = ctx.getSharedPreferences("bb_overlay", Context.MODE_PRIVATE)
    private var lock: View? = null
    private var lockLp: WindowManager.LayoutParams? = null
    private var lockClose: View? = null
    /** On a reel lock: what the ✕ and the phone's Back button do (close the reels section). */
    private var onLockBack: (() -> Unit)? = null
    private var backCallback: Any? = null
    private var intent: View? = null
    private var breathing: ValueAnimator? = null

    val isLockShowing get() = lock != null
    /** A lock over a reel, with its ✕ and the Back button (see [lockAway]); not the Settings notice. */
    val isReelLock get() = lock != null && onLockBack != null
    val isIntentShowing get() = intent != null

    // ---------------------------------------------------------------- floating counter

    /**
     * The brain on its own with today's count under it. It opens its mouth when a new reel comes up and
     * gulps when the reel counts. The user can drag it anywhere; the spot is remembered.
     */
    fun showCounter(watched: Int, budget: Int) {
        if (counter == null) {
            val brain = BrainView(ctx).apply { shadow = true }
            // The number flies up into the brain's mouth, outside its own box, so nothing may clip it.
            val number = FrameLayout(ctx).apply { clipChildren = false; clipToPadding = false }
            val column = LinearLayout(ctx).apply {
                clipChildren = false
                clipToPadding = false
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER_HORIZONTAL
                setPadding(dp(4), dp(2), dp(4), dp(2))
                addView(brain, LinearLayout.LayoutParams(dp(44), dp(44)))
                addView(number, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(20)))
            }
            val metrics = ctx.resources.displayMetrics
            val lp = baseParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                gravity = Gravity.TOP or Gravity.START
                x = positions.getInt("x", metrics.widthPixels - dp(76))
                y = positions.getInt("y", dp(96))
            }
            enableDragging(column, lp)
            if (!add(column, lp)) return
            counter = column
            counterBrain = brain
            counterNumber = number
            counterParams = lp
            lastWatched = -1
        }
        updateCounter(watched, budget)
        wakeCounter()
    }

    /**
     * Shows the counter again and, with auto-hide on, fades it out 3 seconds after the last new reel or count.
     * With auto-hide off it simply stays (and comes back if the setting was just turned off).
     */
    private fun wakeCounter() {
        val view = counter ?: return
        main.removeCallbacks(fadeCounter)
        if (counterHidden || view.alpha < 1f) {
            view.animate().cancel()
            view.animate().alpha(1f).setDuration(150).start()
            setCounterTouchable(true)
            counterHidden = false
        }
        if (config.autoHideCounter) main.postDelayed(fadeCounter, 3_000)
    }

    private fun setCounterTouchable(on: Boolean) {
        val view = counter ?: return
        val lp = counterParams ?: return
        lp.flags = if (on) lp.flags and WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE.inv()
        else lp.flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
        try { wm.updateViewLayout(view, lp) } catch (_: Exception) {}
    }

    fun updateCounter(watched: Int, budget: Int) {
        counter ?: return
        counterBrain?.mood = Mood.of(watched, budget)
        val counted = lastWatched in 0 until watched
        if (counted || (!config.autoHideCounter && counterHidden)) wakeCounter()
        if (counted) main.removeCallbacks(closeMouth)
        setNumber("$watched/$budget", eat = counted)
        lastWatched = watched
    }

    /**
     * A new reel came up: the brain opens its mouth. If the reel isn't counted within [waitMs]
     * (skipped too fast, or an ad), the mouth closes again without a gulp.
     */
    fun counterSawSwipe(waitMs: Long) {
        val brain = counterBrain ?: return
        wakeCounter()
        brain.openMouth()
        main.removeCallbacks(closeMouth)
        main.postDelayed(closeMouth, waitMs)
    }

    /**
     * Shows the count under the brain. [eat]: the brain eats the old number. It flies up into the open mouth,
     * shrinking like something moving far away; the mouth shuts as it arrives, then the new number pops in.
     */
    private fun setNumber(text: String, eat: Boolean) {
        val box = counterNumber ?: return
        val brain = counterBrain
        // Already showing (or eating its way to) this number: a repeat refresh must not cut the animation short.
        if ((box.getChildAt(box.childCount - 1) as? TextView)?.text == text) return
        // A new count arriving mid-animation: finish the previous one at once.
        while (box.childCount > 1) box.getChildAt(0).let { it.animate().cancel(); box.removeView(it) }
        val old = box.getChildAt(0) as? TextView
        val label = TextView(ctx).apply {
            this.text = text
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(Color.WHITE)
            // Dark outline-like shadow keeps the white number readable on any video.
            setShadowLayer(dp(3).toFloat(), 0f, dp(1).toFloat(), Color.argb(200, 0, 0, 0))
        }
        box.addView(label, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        if (old == null || !eat || brain == null) {
            old?.let { box.removeView(it) }
            brain?.takeIf { eat }?.gulp()
            return
        }
        brain.openMouth() // in case the swipe wasn't seen
        // From the number's centre up to the mouth (61% down the brain).
        val numberCentre = box.top + box.height / 2f
        val mouth = brain.top + brain.height * 0.61f
        old.animate()
            .translationY(mouth - numberCentre)
            .scaleX(0.08f).scaleY(0.08f)
            .alpha(0.2f)
            .setDuration(EAT_MS)
            .setInterpolator(AccelerateInterpolator(1.4f))
            .withEndAction {
                box.removeView(old)
                brain.gulp()
            }
            .start()
        // The new number grows from tiny to full size, the opposite of the old one being eaten.
        label.alpha = 0f
        label.scaleX = 0.1f
        label.scaleY = 0.1f
        label.animate().alpha(1f).scaleX(1f).scaleY(1f)
            .setStartDelay(EAT_MS - 60).setDuration(GROW_MS)
            .setInterpolator(DecelerateInterpolator(1.4f))
            .start()
    }

    fun hideCounter() {
        main.removeCallbacks(closeMouth)
        main.removeCallbacks(fadeCounter)
        counterHidden = false
        counter?.let { remove(it) }
        counter = null
        counterBrain = null
        counterNumber = null
        counterParams = null
    }

    private fun enableDragging(view: View, lp: WindowManager.LayoutParams) {
        var startX = 0; var startY = 0
        var downX = 0f; var downY = 0f
        var moved = false
        view.setOnTouchListener { v, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    main.removeCallbacks(fadeCounter) // don't fade away while being dragged
                    startX = lp.x; startY = lp.y
                    downX = e.rawX; downY = e.rawY
                    moved = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = e.rawX - downX; val dy = e.rawY - downY
                    if (!moved && dx * dx + dy * dy > dp(6) * dp(6)) moved = true
                    if (moved) {
                        val metrics = ctx.resources.displayMetrics
                        lp.x = (startX + dx).toInt().coerceIn(0, (metrics.widthPixels - v.width).coerceAtLeast(0))
                        lp.y = (startY + dy).toInt().coerceIn(0, (metrics.heightPixels - v.height).coerceAtLeast(0))
                        try { wm.updateViewLayout(v, lp) } catch (_: Exception) {}
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (moved) positions.edit().putInt("x", lp.x).putInt("y", lp.y).apply()
                    else counterBrain?.poke() // a tap makes the brain wobble
                    if (counter === v) wakeCounter()
                    true
                }
                else -> false
            }
        }
    }

    // ---------------------------------------------------------------- lock screen (Gentle)

    /** Gentle lock: a breathing break, then "Close app" or "5 more reels" (none for the hourly limit). */
    fun showGentleLock(
        watched: Int, budget: Int, appName: String? = null, onClose: () -> Unit, onMore: (() -> Unit)?, onPlay: (() -> Unit)? = null,
        title: String = "Time for a brain break", message: String? = null,
    ) {
        if (lock != null) return
        val parts = lockScreen(Mood.MELTED, title, message ?: limitMessage(watched, budget, appName), breathing = true)
        val actions = parts.actions
        actions.addView(button("Close app", primary = true) { hideLock(); onClose() })
        if (onPlay != null) actions.addView(playButton(onPlay).withTop(8))
        if (onMore != null) actions.addView(button("5 more reels", primary = false) { gentleReadyAt = 0; hideLock(); onMore() }.withTop(8))
        if (!addLock(parts)) return
        quietMedia()
        // One full breath before the buttons appear. Leaving and coming back doesn't start the breath over.
        val now = System.currentTimeMillis()
        if (gentleReadyAt == 0L || now - gentleReadyAt > GENTLE_FORGET_MS) gentleReadyAt = now + GENTLE_BREATH_MS
        val wait = gentleReadyAt - now
        if (wait <= 0) actions.visibility = View.VISIBLE else revealAfterSkeleton(parts.root, actions, wait)
    }

    /** The pulse of the pale placeholders shown instead of the buttons during the breath. */
    private var skeletonPulse: ValueAnimator? = null

    /**
     * During the breath the buttons show as pale green placeholders of the same size, gently pulsing, so it's
     * clear they're coming. After [delayMs] they turn into the real buttons. Nothing can be tapped before that.
     */
    private fun revealAfterSkeleton(root: View, actions: LinearLayout, delayMs: Long) {
        val buttons = (0 until actions.childCount).map { actions.getChildAt(it) }
        for (b in buttons) {
            b.foreground = pill(SKELETON) // covers the label, emoji included
            b.isEnabled = false
        }
        actions.visibility = View.VISIBLE
        skeletonPulse?.cancel()
        skeletonPulse = ObjectAnimator.ofFloat(actions, View.ALPHA, 1f, 0.45f).apply {
            duration = 900
            repeatCount = ValueAnimator.INFINITE
            repeatMode = ValueAnimator.REVERSE
            start()
        }
        main.postDelayed({
            if (lock !== root) return@postDelayed
            skeletonPulse?.cancel()
            skeletonPulse = null
            for (b in buttons) {
                b.foreground = null
                b.isEnabled = true
            }
            actions.alpha = 0f
            actions.animate().alpha(1f).start()
        }, delayMs)
    }

    /** When the current Gentle lock's buttons appear (0 = no Gentle lock started). */
    private var gentleReadyAt = 0L

    /**
     * Firm lock: wait [waitSec] seconds, then "Write a reason for 5 more" opens Brain Bean's reason screen
     * ([onAskReason]). Typing happens there, in a normal app screen, because Samsung phones draw the navigation
     * buttons invisible when a pop-up like this one has the keyboard.
     */
    fun showFirmLock(
        watched: Int, budget: Int, waitSec: Int, appName: String? = null,
        onClose: () -> Unit, onAskReason: () -> Unit, onPlay: (() -> Unit)? = null,
        title: String = "Reel limit reached", message: String? = null,
    ) {
        if (lock != null) return
        val parts = lockScreen(Mood.MELTED, title, message ?: limitMessage(watched, budget, appName), breathing = true)
        val root = parts.root
        val actions = parts.actions
        val countdown = text("", 15f, color = GREY)
        val ask = button("Write a reason for 5 more", primary = false) { hideLock(); onAskReason() }
            .apply { visibility = View.GONE }
        actions.addView(countdown.withTop(12))
        actions.addView(ask.withTop(10))
        actions.addView(button("Close app", primary = true) { hideLock(); onClose() }.withTop(10))
        // The wait keeps counting while they play: it's kept as a time, not as this countdown.
        if (onPlay != null) actions.addView(playButton(onPlay).withTop(10))
        actions.visibility = View.VISIBLE
        if (!addLock(parts)) return
        quietMedia()

        var left = waitSec
        val ticker = object : Runnable {
            override fun run() {
                if (lock !== root) return
                if (left > 0) {
                    countdown.text = "You can ask for more reels in $left s"
                    left--
                    main.postDelayed(this, 1000)
                } else {
                    // The breathing is only for the wait.
                    parts.breath?.visibility = View.GONE
                    breathing?.cancel()
                    breathing = null
                    parts.brain.scaleX = 1f
                    parts.brain.scaleY = 1f
                    countdown.text = "Still want more? Tell yourself why."
                    ask.visibility = View.VISIBLE
                }
            }
        }
        main.post(ticker)
    }

    /** Hard lock: reels stay locked. Only "Close app", plus an emergency unlock if any are left this week. */
    fun showHardLock(
        title: String, message: String, emergencyLeft: Int,
        onClose: () -> Unit, onEmergency: (() -> Unit)?, onPlay: (() -> Unit)? = null, closeLabel: String = "Close app",
    ) {
        if (lock != null) return
        val parts = lockScreen(Mood.MELTED, title, message, breathing = false)
        val actions = parts.actions
        actions.addView(button(closeLabel, primary = true) { hideLock(); onClose() })
        if (onPlay != null) actions.addView(playButton(onPlay).withTop(10))
        if (onEmergency != null && emergencyLeft > 0) {
            var armed = false
            lateinit var emergency: TextView
            emergency = button("Emergency unlock ($emergencyLeft left)", primary = false) {
                if (!armed) {
                    armed = true
                    emergency.text = "Tap again to confirm"
                    emergency.setTextColor(CORAL)
                } else {
                    hideLock(); onEmergency()
                }
            }
            actions.addView(emergency.withTop(10))
        }
        actions.visibility = View.VISIBLE
        if (!addLock(parts)) return
        quietMedia()
    }

    private fun addLock(parts: LockParts): Boolean {
        val lp = lockParams()
        if (!add(parts.root, lp)) return false
        lock = parts.root
        lockLp = lp
        lockClose = parts.close
        return true
    }

    fun hideLock() {
        breathing?.cancel()
        breathing = null
        skeletonPulse?.cancel()
        skeletonPulse = null
        unregisterBack()
        lock?.let { remove(it) }
        lock = null
        lockLp = null
        lockClose = null
        onLockBack = null
        releaseMedia()
    }

    /** A lock over a reel: its \u2715 and the phone's Back button call [onClose]. Its other buttons work as before. */
    fun lockAway(onClose: () -> Unit) {
        val root = lock ?: return
        val close = { if (lock === root) onClose() }
        onLockBack = close
        lockClose?.apply {
            visibility = View.VISIBLE
            setOnClickListener { close() }
        }
    }

    /** Lets the lock take the phone's Back button, instead of it going to the reel app underneath. */
    fun takeBackButton() {
        val root = lock ?: return
        val back = onLockBack ?: return
        val lp = lockLp ?: return
        if (lp.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE == 0) return
        lp.flags = lp.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE.inv()
        try { wm.updateViewLayout(root, lp) } catch (_: Exception) { return }
        // Phones that send Back as a key use LockFrame.dispatchKeyEvent; newer Androids only call this.
        if (Build.VERSION.SDK_INT >= 33) {
            val dispatcher = root.findOnBackInvokedDispatcher() ?: return
            val callback = android.window.OnBackInvokedCallback { back() }
            try {
                dispatcher.registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_OVERLAY, callback)
                backCallback = callback
            } catch (_: Exception) {}
        }
    }

    /** Hands the Back button back to the reel app (Brain Bean presses it there to close the reels). */
    fun releaseBackButton() {
        val root = lock ?: return
        val lp = lockLp ?: return
        unregisterBack()
        onLockBack = null
        lockClose?.setOnClickListener(null)
        if (lp.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE != 0) return
        lp.flags = lp.flags or WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
        try { wm.updateViewLayout(root, lp) } catch (_: Exception) {}
    }

    private fun unregisterBack() {
        val callback = backCallback ?: return
        backCallback = null
        if (Build.VERSION.SDK_INT >= 33) {
            try {
                lock?.findOnBackInvokedDispatcher()
                    ?.unregisterOnBackInvokedCallback(callback as android.window.OnBackInvokedCallback)
            } catch (_: Exception) {}
        }
    }

    /** The lock's outer frame: hands the phone's Back button to [onLockBack] once the lock has it. */
    private inner class LockFrame : FrameLayout(ctx) {
        override fun dispatchKeyEvent(event: KeyEvent): Boolean {
            val back = onLockBack
            if (event.keyCode == KeyEvent.KEYCODE_BACK && back != null) {
                if (event.action == KeyEvent.ACTION_UP && !event.isCanceled) back()
                return true
            }
            return super.dispatchKeyEvent(event)
        }
    }

    // ---------------------------------------------------------------- quieting the reel behind a lock

    private val audio = ctx.getSystemService(AudioManager::class.java)
    private var focusRequest: AudioFocusRequest? = null

    /**
     * Stops the reel behind the lock. Android has no way to pause another app's video, so it's done three ways:
     * audio focus (YouTube and most players pause, and play on when the lock goes), "pause" for apps that
     * listen to it, and the media volume muted while the lock is up, so no app keeps playing out loud.
     */
    private fun quietMedia() {
        if (focusRequest != null) return
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                    .build(),
            )
            .setOnAudioFocusChangeListener { }
            .build()
        try {
            audio.requestAudioFocus(request)
            focusRequest = request
            audio.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PAUSE))
            audio.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MEDIA_PAUSE))
        } catch (_: Exception) {}
        try {
            if (!audio.isStreamMute(AudioManager.STREAM_MUSIC)) {
                // Remembered, so the sound comes back even if the counter is restarted while the lock is up.
                positions.edit().putBoolean(KEY_MUTED, true).commit()
                audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_MUTE, 0)
            }
        } catch (_: Exception) {}
    }

    private fun releaseMedia() {
        focusRequest?.let { try { audio.abandonAudioFocusRequest(it) } catch (_: Exception) {} }
        focusRequest = null
        unmute()
    }

    /** Turns the media volume back on, if a lock turned it off. */
    private fun unmute() {
        if (!positions.getBoolean(KEY_MUTED, false)) return
        try { audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_UNMUTE, 0) } catch (_: Exception) {}
        positions.edit().remove(KEY_MUTED).apply()
    }

    init {
        // The counter stopped while a lock had the sound off: turn it back on.
        unmute()
    }

    /** Shared layout for all lock screens: brain, title, message, optional breathing circle, actions area. */
    private data class LockParts(
        val root: View, val actions: LinearLayout, val brain: View, val message: View, val breath: View?, val close: View,
    )

    private fun lockScreen(mood: Mood, title: String, message: String, breathing: Boolean): LockParts {
        val root = column(MINT_LIGHT)
        root.setPadding(dp(28), dp(24), dp(28), dp(24))
        // On a breathing lock the brain itself breathes: it swells as you breathe in and shrinks as you breathe out.
        val brain = BrainView(ctx).apply { this.mood = mood }
        root.addView(brain, LinearLayout.LayoutParams(dp(if (breathing) 140 else 120), dp(if (breathing) 140 else 120)))
        var breath: View? = null
        if (breathing) {
            val label = text("Breathe in\u2026", 17f, bold = true, color = MINT_DARK).withTop(6)
            root.addView(label)
            startBreathing(brain, label)
            breath = label
        }
        root.addView(text(title, 26f, bold = true).withTop(if (breathing) 16 else 12))
        val messageView = text(message, 16f, color = GREY).withTop(8)
        root.addView(messageView)
        root.addView(View(ctx), LinearLayout.LayoutParams(1, dp(28)))
        val actions = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            visibility = View.INVISIBLE
        }
        root.addView(actions)
        // Small phones (or large text): everything scrolls instead of the last buttons hiding under the screen's edge.
        val scroller = ScrollView(ctx).apply {
            isFillViewport = true
            isVerticalScrollBarEnabled = false
            overScrollMode = View.OVER_SCROLL_NEVER
            setBackgroundColor(MINT_LIGHT)
            defaultFocusHighlightEnabled = false
        }
        scroller.addView(root, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        // The \u2715 shows on reel locks (see lockAway), not on the Settings notice.
        // A white circle, so the \u2715 stands out on the mint background.
        val close = text("\u2715", 20f, bold = true, color = INK).apply {
            contentDescription = "Close"
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.WHITE)
                setStroke(dp(1), SKELETON)
            }
            elevation = dp(3).toFloat()
            visibility = View.GONE
            defaultFocusHighlightEnabled = false
        }
        val frame = LockFrame().apply { defaultFocusHighlightEnabled = false }
        frame.addView(scroller, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        frame.addView(close, FrameLayout.LayoutParams(dp(44), dp(44), Gravity.TOP or Gravity.END).apply {
            topMargin = dp(14)
            marginEnd = dp(14)
        })
        return LockParts(frame, actions, brain, messageView, breath, close)
    }

    /** 4 s in, 4 s out: the brain grows while breathing in and shrinks while breathing out. */
    private fun startBreathing(brain: View, label: TextView) {
        var inhale = true
        breathing = ObjectAnimator.ofPropertyValuesHolder(
            brain,
            PropertyValuesHolder.ofFloat(View.SCALE_X, 0.78f, 1.05f),
            PropertyValuesHolder.ofFloat(View.SCALE_Y, 0.78f, 1.05f),
        ).apply {
            duration = 4000
            interpolator = android.view.animation.AccelerateDecelerateInterpolator()
            repeatCount = ValueAnimator.INFINITE
            repeatMode = ValueAnimator.REVERSE
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationRepeat(animation: Animator) {
                    inhale = !inhale
                    label.text = if (inhale) "Breathe in\u2026" else "Breathe out\u2026"
                }
            })
            start()
        }
    }

    private fun limitMessage(watched: Int, budget: Int, appName: String?) =
        if (appName == null) "You've watched $watched reels today. Your goal was $budget."
        else "You've watched $watched reels on $appName today. Your $appName limit was $budget."

    // ---------------------------------------------------------------- intent pause

    fun showIntent(waitSec: Int, onReason: (String) -> Unit, onClose: () -> Unit) {
        if (intent != null) return
        val root = column(MINT_LIGHT)
        root.addView(text("🧠🤔", 64f, bold = false))
        root.addView(text("Why are you here?", 26f, bold = true).withTop(12))
        root.addView(text("Take a second. Opening reels on autopilot is how hours disappear.", 16f, color = GREY).withTop(8))

        val buttons = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            visibility = View.INVISIBLE
        }
        for (reason in listOf("I'm bored", "I want to relax", "Looking for something")) {
            buttons.addView(button(reason, primary = false) { hideIntent(); onReason(reason) }.withTop(10))
        }
        buttons.addView(button("Close app", primary = true) { hideIntent(); onClose() }.withTop(18))
        root.addView(buttons, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(28) })

        if (!add(root, lockParams())) return
        intent = root
        main.postDelayed({ buttons.visibility = View.VISIBLE; buttons.alpha = 0f; buttons.animate().alpha(1f).start() }, waitSec * 1000L)
    }

    fun hideIntent() {
        intent?.let { remove(it) }
        intent = null
    }

    fun hideAll() { hideCounter(); hideLock(); hideIntent() }

    // ---------------------------------------------------------------- helpers

    /** Full-screen pop-up that stops above the navigation bar, so Back and Home always stay usable. */
    private fun lockParams() = WindowManager.LayoutParams(
        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT,
        WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
        PixelFormat.TRANSLUCENT,
    )

    private fun baseParams(w: Int, h: Int) = WindowManager.LayoutParams(
        w, h,
        WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
        PixelFormat.TRANSLUCENT,
    )

    private fun add(v: View, lp: WindowManager.LayoutParams): Boolean =
        try { wm.addView(v, lp); true } catch (e: Exception) { false }

    private fun remove(v: View) {
        try { wm.removeView(v) } catch (_: Exception) {}
    }

    private fun column(bg: Int) = LinearLayout(ctx).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
        setBackgroundColor(bg)
        setPadding(dp(28), dp(48), dp(28), dp(48))
        isClickable = true // swallow touches so the reel underneath can't be scrolled
        // After a key press (Back, Home) Android otherwise greys out the whole screen as a "focus" highlight.
        defaultFocusHighlightEnabled = false
    }

    private fun text(s: String, sp: Float, bold: Boolean = false, color: Int = INK) = TextView(ctx).apply {
        text = s
        setTextSize(TypedValue.COMPLEX_UNIT_SP, sp)
        setTextColor(color)
        gravity = Gravity.CENTER
        if (bold) typeface = Typeface.DEFAULT_BOLD
    }

    private fun button(label: String, primary: Boolean, onClick: () -> Unit) = TextView(ctx).apply {
        text = label
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 17f)
        typeface = Typeface.DEFAULT_BOLD
        gravity = Gravity.CENTER
        minWidth = dp(240)
        setPadding(dp(24), dp(14), dp(24), dp(14))
        if (primary) {
            setTextColor(Color.WHITE)
            background = pill(MINT)
        } else {
            setTextColor(INK)
            background = pill(Color.WHITE)
        }
        defaultFocusHighlightEnabled = false
        setOnClickListener { onClick() }
    }

    /** Opens Scroll Stopper in Brain Bean. Never unlocks reels. */
    private fun playButton(onPlay: () -> Unit) = button("\uD83C\uDFAE Play Scroll Stopper instead", primary = false) { hideLock(); onPlay() }

    private fun pill(color: Int) = GradientDrawable().apply {
        cornerRadius = dp(28).toFloat()
        setColor(color)
    }

    private fun <T : View> T.withTop(dpTop: Int): T = apply {
        layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
        ).apply { topMargin = dp(dpTop) }
    }

    private fun dp(v: Int) = (v * ctx.resources.displayMetrics.density).toInt()

    companion object {
        val MINT = Color.parseColor("#2EC4A6")
        val MINT_LIGHT = Color.parseColor("#E3F8F3")
        val MINT_DARK = Color.parseColor("#1E9E85")
        /** Pale green for the button placeholders (and the \u2715's ring): visible on the mint background. */
        val SKELETON = Color.parseColor("#BDEBDF")
        val CORAL = Color.parseColor("#FF6B6B")
        val INK = Color.parseColor("#1B2430")
        val GREY = Color.parseColor("#5B6573")
        private const val GENTLE_BREATH_MS = 8000L
        /** How long the brain takes to eat the old number. */
        private const val EAT_MS = 500L
        /** How long the new number takes to grow in. */
        private const val GROW_MS = 350L
        private const val GENTLE_FORGET_MS = 30 * 60 * 1000L
        private const val KEY_MUTED = "lock_muted"
    }
}
