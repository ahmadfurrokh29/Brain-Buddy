package com.brainbean.app.service

import android.accessibilityservice.AccessibilityService
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.content.pm.ApplicationInfo
import android.graphics.Rect
import android.view.accessibility.AccessibilityNodeInfo
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.text.format.DateFormat
import java.util.Date
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.accessibility.AccessibilityEvent
import com.brainbean.app.core.Config
import com.brainbean.app.core.CountBus
import com.brainbean.app.core.Db
import com.brainbean.app.core.HourlyLimit
import com.brainbean.app.core.ManagedSync
import com.brainbean.app.core.ParentAlerts
import com.brainbean.app.core.SessionGuard
import com.brainbean.app.core.CloudBackup
import com.brainbean.app.core.SquadSync
import com.brainbean.app.core.TargetApps
import com.brainbean.app.core.TrustedClock
import com.brainbean.app.widget.BrainWidgetProvider

/**
 * Counts reels.
 *
 * How a reel is counted:
 *  - Android tells us something scrolled or changed in a tracked app.
 *  - We check the reels screen is open and read the fingerprint of the reel on screen.
 *  - A new fingerprint starts a timer. If the reel is still there after the watch time
 *    (default 3 s) it counts as WATCHED; if the user flicks past first it is SKIMMED.
 *  - Ads and reels already counted today are never counted.
 */
class ReelCounterService : AccessibilityService() {

    private val main = Handler(Looper.getMainLooper())
    private lateinit var config: Config
    private lateinit var db: Db
    private lateinit var overlays: Overlays
    private lateinit var notifier: Notifier

    /** Package of the app whose reels screen is open, or null. */
    private var reelsPkg: String? = null

    private var curKey: String? = null
    /**
     * The reel that was counted last. It may be watched to the end even if it used up the limit: with a goal
     * of 15 the 15th reel plays, and the lock comes up when the user moves on to the 16th.
     */
    private var lastCountedKey: String? = null
    private var curTexts: List<String>? = null
    private var curStart = 0L
    private var curDone = false
    /** The current reel came up under a lock: it wasn't watched, so leaving it isn't a skim. */
    private var curBlocked = false
    private var curIsAd = false
    /** The page on screen isn't a reel (profile suggestions): neither watched nor skimmed. */
    private var curNotReel = false

    /** A swipe happened since the current reel started. Reels only change with a swipe (or auto-advance). */
    private var pendingScroll = false
    private var lastScrollAt = 0L
    private var lastFallbackPage = 0L

    /**
     * Per app: on how many different reels each text appeared. Texts seen on 3+ reels are buttons
     * and labels ("Dislike this video", the app's tabs…), not reel content, so they are ignored.
     */
    private val chrome = HashMap<String, HashMap<String, Int>>()
    /** Apps that show readable reel text. For these we never fall back to "one reel per swipe". */
    private val appsWithText = HashSet<String>()

    /** Reel number on screen as reported by the app's pager, and the number of the current reel. -1 = unknown. */
    private var pagerIndex = -1
    private var curIndex = -1
    /** Which list reported the number. Facebook's outer tab switcher reports its own numbers too. */
    private var pagerSource: String? = null
    private var curIndexSource: String? = null
    private var emptySince = 0L
    private var ticksInReels = 0
    private val debug by lazy { (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0 }
    private var fallbackCounter = 0
    private var evalScheduled = false

    private var day = ""
    private val counted = HashSet<String>()
    private var unsavedMs = 0L
    private val screen = Rect()

    private val evaluateRunnable = Runnable { evalScheduled = false; safe("evaluate") { evaluate() } }
    private val watchCheck = Runnable { safe("watchTimer") { onWatchTimer() } }
    private val tick = object : Runnable {
        override fun run() {
            safe("tick") { onTick() }
            main.postDelayed(this, 1000)
        }
    }

    /**
     * An uncaught error inside an accessibility service kills it, while Android still shows it as "on".
     * Every entry point goes through here so one bad screen or database hiccup can't stop counting.
     */
    private inline fun safe(where: String, block: () -> Unit) {
        try {
            block()
        } catch (t: Throwable) {
            Log.e(TAG, "Error in $where", t)
            lastError = "$where: ${t.javaClass.simpleName}: ${t.message}"
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        backToAppIfAsked()
        config = Config(this)
        db = Db.get(this)
        overlays = Overlays(this)
        notifier = Notifier(this, config)
        TrustedClock.anchorIfRestarted(this)
        basePackages = serviceInfo?.packageNames?.toSet()
        updateWatchedApps()
        refreshDay()
        updateStepListener()
        scheduleFocusEnd()
        instance = this
        lastEventAt = System.currentTimeMillis()
        main.post(tick)
        registerSystemEvents()
        ManagedSync.start(this)
        SessionGuard.start(this)
        // Parent control: counting is back on; was a restart missed (safe mode)? Keep the hourly check going.
        CountingCheck.countingRunning(this)
        CountingCheck.checkMissedRestart(this)
        if (config.isManaged) CountingCheck.schedule(this)
        CountBus.emit()
    }

    /**
     * Home, Recents and the power button. Brain Bean only gets events from the reel apps, so without
     * these it noticed the user had left only seconds later, and the lock stayed on top of the home screen.
     */
    private val systemEvents = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = safe("systemEvent") {
            when (intent.action) {
                Intent.ACTION_CLOSE_SYSTEM_DIALOGS -> {
                    val reason = intent.getStringExtra("reason")
                    log("system dialogs closed: $reason")
                    if (reason == "homekey" || reason == "recentapps") {
                        // One press of Home closes the reel app and the lock together.
                        if (reelsPkg != null || overlays.isReelLock) leaveOnPurpose()
                    }
                }
                // Turning the screen off on a lock: go home, so the reel doesn't start playing again
                // behind the lock when the screen comes back on.
                Intent.ACTION_SCREEN_OFF -> {
                    // The lock may already be gone: the every-second check closes it as soon as the
                    // screen goes dark, which can be just before this message arrives.
                    val showing = overlays.isLockShowing || overlays.isIntentShowing
                    if (showing || System.currentTimeMillis() - lockLeftAt < 5000) {
                        if (showing) goHome()
                        // While the phone goes to sleep Android ignores Home, so the reel app is still on top
                        // behind the lock screen. Send it home the moment the phone is unlocked instead.
                        homeOnUnlock = true
                    }
                }
                // Parent control: the clock or time zone was changed.
                Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> TrustedClock.check(context)
                Intent.ACTION_USER_PRESENT -> {
                    if (homeOnUnlock) {
                        homeOnUnlock = false
                        log("unlocked after a lock: going home")
                        // Ignore the reel app while it animates away, so its lock doesn't flash up again.
                        leftPkg = lockLeftPkg
                        leftAt = System.currentTimeMillis()
                        pauseMedia()
                        performGlobalAction(GLOBAL_ACTION_HOME)
                    }
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun registerSystemEvents() {
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_CLOSE_SYSTEM_DIALOGS)
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_USER_PRESENT)
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
        }
        try {
            if (Build.VERSION.SDK_INT >= 33) registerReceiver(systemEvents, filter, Context.RECEIVER_EXPORTED)
            else registerReceiver(systemEvents, filter)
        } catch (_: Exception) {}
        // Installed while the counter wasn't running: catch up now.
        if (config.trackNewlyInstalledApps()) CountBus.emit()
        val installs = IntentFilter(Intent.ACTION_PACKAGE_ADDED).apply { addDataScheme("package") }
        try {
            if (Build.VERSION.SDK_INT >= 33) registerReceiver(appInstalled, installs, Context.RECEIVER_EXPORTED)
            else registerReceiver(appInstalled, installs)
        } catch (_: Exception) {}
    }

    /** A supported app was just installed (not updated): start tracking it straight away. */
    private val appInstalled = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = safe("appInstalled") {
            if (intent.getBooleanExtra(Intent.EXTRA_REPLACING, false)) return@safe
            val pkg = intent.data?.schemeSpecificPart ?: return@safe
            if (TargetApps.find(pkg) == null) return@safe
            if (config.trackNewlyInstalledApps()) {
                log("newly installed $pkg: now tracked")
                CountBus.emit()
            }
        }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) = safe("event") { onEvent(event) }

    private fun onEvent(event: AccessibilityEvent) {
        val pkg = event.packageName?.toString() ?: return
        if (pkg in SettingsGuard.PACKAGES) {
            if (config.isGuarded()) scheduleGuardCheck()
            return
        }
        if (TargetApps.find(pkg) == null) return
        lastEventAt = System.currentTimeMillis()
        if (event.eventType == AccessibilityEvent.TYPE_VIEW_SCROLLED && isReelSwipe(event)) {
            pendingScroll = true
            lastScrollAt = lastEventAt
            // The floating brain opens its mouth for the new reel; it gulps if the reel counts.
            if (reelsPkg == pkg && config.floatingCounter) {
                overlays.counterSawSwipe(config.dwellSec * 1000L + SETTLE_MS + MOUTH_GRACE_MS)
            }
            // Pagers (Instagram, Facebook) report which reel number is on screen. YouTube reports -1.
            if (event.fromIndex >= 0 && event.fromIndex == event.toIndex) {
                pagerIndex = event.fromIndex
                pagerSource = event.className?.toString()
            }
        }
        // Reels screens send many events per second (video progress); look at the screen at most every 250 ms.
        scheduleEvaluate(250)
    }

    /**
     * Only a big view scrolling is a reel swipe. Small views scroll all the time on reels
     * (Instagram's sliding song title), and treating those as swipes delayed counting.
     */
    private fun isReelSwipe(event: AccessibilityEvent): Boolean {
        val source = event.source ?: return false
        val r = Rect()
        source.getBoundsInScreen(r)
        return r.height() >= resources.displayMetrics.heightPixels * 0.4
    }

    private fun scheduleEvaluate(delayMs: Long) {
        if (evalScheduled) return
        evalScheduled = true
        main.postDelayed(evaluateRunnable, delayMs)
    }

    private fun log(msg: String) {
        if (debug) Log.d(TAG, msg)
    }

    override fun onInterrupt() {}

    override fun onDestroy() {
        // Turned off by hand (its switch is off now, which isn't so when Android restarts the counter):
        // the parent hears about it straight away, not at the next hourly check.
        safe("offAlert") {
            if (::config.isInitialized && config.isGuarded() && !CountingCheck.isEnabled(this)) {
                CountingCheck.reportOff(this, "switchedOff")
            }
        }
        main.removeCallbacksAndMessages(null)
        try { unregisterReceiver(systemEvents) } catch (_: Exception) {}
        try { unregisterReceiver(appInstalled) } catch (_: Exception) {}
        stepListener?.let { getSystemService(SensorManager::class.java)?.unregisterListener(it) }
        stepListener = null
        if (::overlays.isInitialized) overlays.hideAll()
        flushTime()
        instance = null
        CountBus.emit()
        super.onDestroy()
    }

    // ---------------------------------------------------------------- core loop

    private fun evaluate() {
        val root = rootInActiveWindow ?: return
        val pkg = root.packageName?.toString()
        // Our reason screen (Firm lock) is in front for a moment; that isn't leaving the reels app.
        if (pkg == packageName) return
        val app = TargetApps.find(pkg)
        if (app == null || !config.isTracked(app.pkg) || config.isPaused()) {
            if (reelsPkg != null) leaveReels()
            return
        }
        refreshDay()
        root.getBoundsInScreen(screen)
        if (screen.isEmpty) resources.displayMetrics.let { screen.set(0, 0, it.widthPixels, it.heightPixels) }

        if (!ReelDetector.isReelsScreen(root, app, screen)) {
            if (reelsPkg != null) log("not a reels screen any more")
            if (reelsPkg != null) leaveReels()
            pendingScroll = false
            return
        }
        if (reelsPkg != app.pkg) {
            // Just left this app with Home or "Close app": while it animates away it still looks open.
            // Entering it again here is what made the lock flash back for a moment.
            val sinceLeft = System.currentTimeMillis() - leftAt
            if (app.pkg == leftPkg && sinceLeft < LEAVE_GRACE_MS) {
                scheduleEvaluate(LEAVE_GRACE_MS - sinceLeft + 50)
                return
            }
            enterReels(app.pkg)
        }

        // Mid-swipe the screen shows two half reels. Wait until the swipe has settled.
        val now = System.currentTimeMillis()
        val sinceScroll = now - lastScrollAt
        if (sinceScroll < SETTLE_MS) {
            scheduleEvaluate(SETTLE_MS - sinceScroll + 20)
            return
        }

        val snap = ReelDetector.snapshot(root, app, screen)
        if (snap.notReel) {
            // Profile suggestions between reels. Their cards change while you look at them, which made
            // each new set of profiles count as a new reel. Leave the last real reel and count nothing.
            if (!curNotReel) {
                log("suggestions page, not a reel: not counted")
                finishReel()
                curKey = "not-a-reel-${System.currentTimeMillis()}"
                curNotReel = true
                curDone = true
                main.removeCallbacks(watchCheck)
            }
            pendingScroll = false
            return
        }
        val texts = withoutChrome(app.pkg, snap.texts).take(8)
        if (texts.isNotEmpty()) emptySince = 0L
        if (texts.isNotEmpty()) {
            val cur = curTexts
            if (cur != null) {
                val overlap = ReelDetector.overlap(cur, texts)
                // Same reel if at least half its texts are still there (a caption expanding or
                // "Use this sound" popping up keeps the rest). Mostly different texts are a new reel,
                // even without a swipe event: YouTube, Snapchat and Reddit don't always send one.
                val sameReel = overlap >= 0.5
                if (sameReel) {
                    if (snap.isAd) curIsAd = true
                    if (pendingScroll && now - lastScrollAt < SWIPE_RECHECK_MS) {
                        // Swiped, but the app still shows the old reel's texts (YouTube swaps them in late
                        // and sends no event when it does). Keep looking until the new reel shows up.
                        scheduleEvaluate(250)
                        return
                    }
                    if (pendingScroll) log("swipe but same reel (overlap=$overlap) now=${texts.take(3)}")
                    pendingScroll = false
                    return
                }
                if (!pendingScroll && pagerIndex >= 0 && pagerIndex == curIndex && pagerSource == curIndexSource) {
                    // No swipe and the app says the same reel number is still on screen: the texts changed
                    // because something covers the reel for a moment (Instagram's "AI content" label), not
                    // because a new reel came up. Counting that made one reel count twice.
                    log("same reel number $pagerIndex, texts changed without a swipe: ignored ${texts.take(2)}")
                    return
                }
            }
            appsWithText.add(app.pkg)
            learnChrome(app.pkg, snap.texts)
            startReel(keyFor(texts), texts, snap.isAd)
        } else if ((app.showsText && curKey == null) ||
            (waitingForText(now) && (app.showsText || app.pkg in appsWithText || curKey == null))
        ) {
            // Just opened the app: the first reel always gets its caption, never a guessed count.
            // The reel is still loading its caption. Look again shortly instead of guessing.
            if (pendingScroll && now - emptySince < 300) log("waiting for texts, raw=${snap.texts.take(4)}")
            scheduleEvaluate(300)
            return
        } else if (app.showsText || app.pkg in appsWithText) {
            // An app that shows reel text showed none for a moment (TikTok between two videos). That isn't a
            // reel: counting it here added reels nobody watched. Wait for the next reel's text instead.
            log("no text for a while in ${app.name}: not counted")
        } else if (curKey == null || (pendingScroll && now - lastFallbackPage > 800)) {
            // The app shows no readable text: fall back to one reel per swipe.
            lastFallbackPage = now
            fallbackCounter++
            startReel("swipe-$now-$fallbackCounter", null, snap.isAd)
        }
        pendingScroll = false
    }

    /**
     * Gives a reel time to show its caption before falling back to "one reel per swipe":
     * a short wait after a swipe (the user is clearly on a new reel), longer when entering an app.
     */
    private fun waitingForText(now: Long): Boolean {
        if (emptySince == 0L) emptySince = now
        val limit = if (pendingScroll) SWIPE_TEXT_WAIT_MS else TEXT_WAIT_MS
        return now - emptySince < limit
    }

    private fun withoutChrome(pkg: String, texts: List<String>): List<String> {
        val seen = chrome[pkg] ?: return texts
        return texts.filter { (seen[it] ?: 0) < CHROME_MIN_REELS }
    }

    private fun learnChrome(pkg: String, texts: List<String>) {
        val seen = chrome.getOrPut(pkg) { HashMap() }
        if (seen.size > 3000) seen.clear()
        for (t in texts) seen[t] = (seen[t] ?: 0) + 1
    }

    /**
     * Reels seen at each feed position (Instagram and Facebook report it), with their key and texts.
     * Safety net for the key: if a reel comes back to the same position with mostly the same texts but a
     * label that comes and goes changed its key, it keeps its first key, so it isn't counted again.
     */
    private val seenAtPosition = HashMap<Int, Pair<String, List<String>>>()
    private var seenSource: String? = null
    private var seenPkg: String? = null

    /**
     * Reels seen today (newest last), for apps that don't report feed positions (TikTok, YouTube): a reel
     * whose caption and most texts match one of these keeps that reel's key, so a label that comes and goes
     * can't make it count again.
     */
    private val recentReels = ArrayDeque<Pair<String, List<String>>>()

    private fun keyFor(texts: List<String>): String {
        val key = byPosition(texts, ReelDetector.key(texts))
        if (key in counted) return key
        val match = recentReels.lastOrNull { it.first != key && ReelDetector.sameReel(it.second, texts) }
        if (match != null) {
            log("same reel as ${match.first} (texts mostly match), key $key -> keeping it")
            return match.first
        }
        recentReels.addLast(key to texts)
        if (recentReels.size > RECENT_REELS) recentReels.removeFirst()
        return key
    }

    private fun byPosition(texts: List<String>, key: String): String {
        // The position is only up to date right after a swipe (on opening the feed it can lag one reel behind).
        if (pagerIndex < 0 || !pendingScroll) return key
        if (pagerSource != seenSource) {
            seenAtPosition.clear()
            seenSource = pagerSource
        }
        val before = seenAtPosition[pagerIndex]
        if (before != null && before.first != key && ReelDetector.overlap(before.second, texts) >= 0.5) {
            log("position $pagerIndex: same reel, key changed $key -> keeping ${before.first}")
            return before.first
        }
        seenAtPosition[pagerIndex] = key to texts
        return key
    }

    private fun startReel(key: String, texts: List<String>?, isAd: Boolean) {
        log("new reel $key ad=$isAd swipe=$pendingScroll index=$pagerIndex texts=$texts")
        finishReel()
        recordFlownPastReels()
        val now = System.currentTimeMillis()
        // The reel appeared when the swipe ended, not when its caption finished loading
        // (YouTube fades its texts in ~1.5 s later). The watch time runs from the swipe.
        val shownSince = if (pendingScroll && now - lastScrollAt < MAX_TEXT_DELAY_MS) lastScrollAt else now
        curKey = key
        curTexts = texts
        curStart = shownSince
        curDone = false
        curBlocked = false
        curIsAd = isAd
        curNotReel = false
        // A new reel: if the last one used up the limit, this is where the lock comes up.
        if (reelsPkg != null && enforceLimits()) return
        main.removeCallbacks(watchCheck)
        main.postDelayed(watchCheck, (config.dwellSec * 1000L - (now - shownSince)).coerceAtLeast(0))
    }

    /**
     * A very fast flick can pass reels before their caption is ever read. When the app reports reel
     * numbers (e.g. 41 → 45), the reels in between (42, 43, 44) were seen for a split second: skimmed.
     */
    private fun recordFlownPastReels() {
        val pkg = reelsPkg ?: return
        val from = curIndex
        val sameList = curIndexSource == pagerSource
        curIndex = pagerIndex
        curIndexSource = pagerSource
        if (from < 0 || pagerIndex < 0 || !sameList) return
        val missed = pagerIndex - from - 1
        if (missed <= 0) return
        // Cap it: a jump of dozens means the app reloaded its list, not that the user flew past them.
        if (missed > MAX_FLOWN_PAST) return
        for (i in from + 1 until pagerIndex) {
            val key = "pass-$pkg-$i-${System.currentTimeMillis()}"
            counted.add(key)
            db.insertEvent(day, pkg, key, "skimmed")
        }
        log("flown past $missed reels ($from → $pagerIndex), saved as skimmed")
        CountBus.emit()
    }

    /** Called when the user moves on from a reel: if it never reached the watch time, it was skimmed. */
    private fun finishReel() {
        val key = curKey ?: return
        val pkg = reelsPkg ?: return
        val shown = System.currentTimeMillis() - curStart
        // With "Ignore ads" off, ads are treated like any other reel, so a quickly skipped ad is skimmed too.
        val ignoredAd = curIsAd && config.ignoreAds
        if (!curDone && !curBlocked && !ignoredAd && !curNotReel && shown > 300 && key !in counted) {
            log("skimmed $key after ${shown}ms")
            counted.add(key)
            db.insertEvent(day, pkg, key, "skimmed")
            CountBus.emit()
        }
        curKey = null
        curTexts = null
    }

    private fun onWatchTimer() {
        val key = curKey ?: return
        val pkg = reelsPkg ?: return
        if (curDone) return
        curDone = true
        if (curIsAd) {
            if (config.ignoreAds) { log("ad ignored $key"); db.insertEvent(day, pkg, key, "ad"); return }
        }
        if (key in counted) {
            // Skimmed earlier and now watched properly: upgrade instead of counting twice.
            if (!db.upgradeSkimmed(day, key)) { log("already counted $key"); return }
            log("upgraded skim to watched $key")
        } else {
            counted.add(key)
            db.insertEvent(day, pkg, key, "watched")
            log("WATCHED $key")
        }
        afterCount()
    }

    private fun afterCount() {
        lastCountedKey = curKey
        val watched = db.watchedCount(day)
        val allowance = config.allowanceToday()
        if (config.floatingCounter) overlays.updateCounter(watched, allowance)
        notifier.onCount(watched, allowance)
        BrainWidgetProvider.refresh(this)
        CountBus.emit()
        // Saved online every 30 minutes at most (see onTick); here they only learn that something changed.
        config.markChanged()
        SquadSync.pending = true
        ManagedSync.pending = true
        enforceLimits()
    }

    // ---------------------------------------------------------------- entering / leaving reels

    private fun enterReels(pkg: String) {
        log("enter reels $pkg")
        finishReel()
        if (pkg != seenPkg) {
            // Feed positions only mean something within one app.
            seenAtPosition.clear()
            seenPkg = pkg
        }
        reelsPkg = pkg
        curTexts = null
        pendingScroll = false
        pagerIndex = -1
        curIndex = -1
        pagerSource = null
        curIndexSource = null
        val watched = db.watchedCount(day)
        val allowance = config.allowanceToday()
        if (config.floatingCounter) overlays.showCounter(watched, allowance)
        val now = System.currentTimeMillis()
        when {
            enforceLimits() -> {}
            config.intentPause && now - config.lastIntentAt > INTENT_COOLDOWN_MS -> {
                config.lastIntentAt = now
                overlays.showIntent(
                    config.intentWaitSec,
                    onReason = { reason -> safe("intentReason") { db.insertIntent(day, pkg, reason); CountBus.emit() } },
                    onClose = { safe("intentClose") { db.insertIntent(day, pkg, "Closed"); goHome() } },
                )
            }
        }
    }

    private fun leaveReels() {
        log("leave reels $reelsPkg")
        finishReel()
        main.removeCallbacks(watchCheck)
        flushTime()
        if (overlays.isLockShowing || overlays.isIntentShowing) {
            lockLeftAt = System.currentTimeMillis()
            lockLeftPkg = reelsPkg
        }
        reelsPkg = null
        overlays.hideAll()
    }

    // ---------------------------------------------------------------- parent control: protected settings

    /** The reel apps from the service's settings. On a managed phone Settings and the like are added. */
    private var basePackages: Set<String>? = null

    /**
     * Brain Bean only hears from the reel apps. While a parent manages this phone (and hasn't paused it),
     * it also hears from Settings, the uninstall prompt and the Play Store, to guard its own pages there.
     */
    private fun updateWatchedApps() {
        val base = basePackages ?: return
        val info = serviceInfo ?: return
        val wanted = if (config.isGuarded()) base + SettingsGuard.PACKAGES else base
        if (info.packageNames?.toSet() == wanted) return
        info.packageNames = wanted.toTypedArray()
        serviceInfo = info
    }

    private val guardNames by lazy {
        SettingsGuard.Names(
            app = applicationInfo.loadLabel(packageManager).toString(),
            service = getString(com.brainbean.app.R.string.accessibility_label),
        )
    }
    private var guardScheduled = false
    private var guardBlockedAt = 0L
    private val guardCheck = Runnable { guardScheduled = false; safe("guard") { checkGuard() } }

    private fun scheduleGuardCheck() {
        if (guardScheduled) return
        guardScheduled = true
        main.postDelayed(guardCheck, 80)
    }

    private fun checkGuard() {
        if (!config.isGuarded()) return
        // The notice is already covering the page (it leaves only when OK is tapped), or Back is still going through.
        if (overlays.isLockShowing || SystemClock.uptimeMillis() - guardBlockedAt < 1500) return
        val root = rootInActiveWindow ?: return
        val pkg = root.packageName?.toString() ?: return
        if (pkg !in SettingsGuard.PACKAGES) return
        val page = SettingsGuard.protectedPage(root, pkg, guardNames) ?: return
        if (SettingsGuard.isAllowed(page)) return
        log("protected page ($page) in $pkg: covered")
        CountingCheck.settingsBlocked(this, page)
        val parent = config.managedBy.ifEmpty { "your parent" }
        // Covers the page at once and stays until OK, which goes back to the page before (the list of apps,
        // the accessibility list…), not out of Settings altogether.
        overlays.showHardLock(
            "Ask $parent",
            "$parent manages Brain Bean on this phone, so its settings are locked. If something needs " +
                "changing, $parent can pause parent control from their phone.",
            emergencyLeft = 0,
            onClose = {
                safe("guardOk") {
                    // Unless the child already left it with the phone's own Back button.
                    val now = rootInActiveWindow
                    val still = now?.packageName?.toString()?.let { p ->
                        p in SettingsGuard.PACKAGES && SettingsGuard.protectedPage(now, p, guardNames) != null
                    } ?: false
                    guardBlockedAt = SystemClock.uptimeMillis()
                    if (still) performGlobalAction(GLOBAL_ACTION_BACK)
                }
            },
            onEmergency = null,
            closeLabel = "OK",
        )
    }

    /** Parent control started, ended, or was paused or resumed: apply it to what's blocked now. */
    fun parentRulesChanged() = main.post {
        safe("parentRules") {
            updateWatchedApps()
            // Only a reel lock is re-checked: the "Ask your parent" notice over Settings stays until OK.
            if (reelsPkg == null) return@safe
            if (overlays.isLockShowing) recheckLock() else enforceLimits()
        }
    }

    // ---------------------------------------------------------------- limits and locks

    /**
     * Shows the right lock screen if reels aren't allowed right now (only the reels screen is covered;
     * messages, stories and the rest of the app still work). Returns true when a lock is showing.
     */
    private fun enforceLimits(): Boolean {
        if (overlays.isLockShowing) return true
        val locked = showLockIfNeeded()
        if (locked && overlays.isLockShowing) lockInPlace()
        return locked
    }

    /**
     * A lock just came up over a reel. The reel stays where it is under the lock (its sound is silenced, see
     * Overlays.quietMedia), so "5 more reels" carries on right there. The lock's \u2715 and the phone's Back
     * button close the reels section instead, back to the app's home feed; "Close app" leaves the app.
     */
    private fun lockInPlace() {
        val pkg = reelsPkg ?: return
        // The reel under the lock isn't being watched: no watch time, and it isn't a skim either.
        main.removeCallbacks(watchCheck)
        curBlocked = !curDone
        overlays.hideIntent()
        overlays.lockAway(onClose = { safe("lockX") { closeReelsSection(pkg) } })
        overlays.takeBackButton()
    }

    /** An unlock while the reel is still under the lock: it carries on, and counts once it's watched. */
    private fun resumeReel() {
        if (reelsPkg == null || curKey == null || curDone) return
        curBlocked = false
        curStart = System.currentTimeMillis()
        main.removeCallbacks(watchCheck)
        main.postDelayed(watchCheck, config.dwellSec * 1000L)
    }

    /**
     * The lock's \u2715 or Back: leave the reels section for the app's home feed (Back, like the user would).
     * The lock stays on top until the reels are gone. TikTok is reels from its first screen: home screen.
     */
    private fun closeReelsSection(pkg: String) {
        leftPkg = pkg
        leftAt = System.currentTimeMillis()
        val app = TargetApps.find(pkg)
        if (app?.wholeFeedIsReels == true) {
            goHome()
            return
        }
        if (app?.tapsHomeTab == true) {
            // The lock goes at once; then the app's Home tab (or, without one, a single Back). Never a second
            // Back: that closed YouTube. If the reels are somehow still there, the lock simply comes back.
            leaveOnPurpose()
            main.postDelayed({
                safe("homeTab") { if (!tapHomeTab(pkg)) performGlobalAction(GLOBAL_ACTION_BACK) }
            }, BACK_DELAY_MS)
            return
        }
        // Back has to reach the reel app, not the lock.
        overlays.releaseBackButton()
        main.postDelayed({
            safe("lockBack") {
                performGlobalAction(GLOBAL_ACTION_BACK)
                checkReelsClosed(pkg, retries = 1)
            }
        }, BACK_DELAY_MS)
    }

    /**
     * After Back: look every [CLOSE_CHECK_MS] whether the reels closed (apps animate out at their own pace).
     * Only if the reel player is still there after [CLOSE_WAIT_MS] (Back only closed a comment sheet or the
     * like) is Back pressed once more, and after that the phone goes home. Pressing again too early closed
     * YouTube altogether instead of leaving the user on its home page.
     */
    private fun checkReelsClosed(pkg: String, retries: Int, waited: Long = 0) {
        main.postDelayed({
            safe("reelsClosed") {
                if (!overlays.isLockShowing) return@safe // the reels closed and the lock went with them
                if (!stillInReels(pkg)) {
                    leaveOnPurpose()
                    return@safe
                }
                val now = waited + CLOSE_CHECK_MS
                leftAt = System.currentTimeMillis()
                if (now < CLOSE_WAIT_MS) {
                    checkReelsClosed(pkg, retries, now)
                } else if (retries > 0) {
                    performGlobalAction(GLOBAL_ACTION_BACK)
                    checkReelsClosed(pkg, retries - 1)
                } else {
                    log("reels still open behind the lock: going home")
                    goHome()
                }
            }
        }, CLOSE_CHECK_MS)
    }

    /**
     * Taps [pkg]'s Home tab in its bottom bar: the tab named "Home", or else the first tab of YouTube's bottom
     * bar (other languages). Returns false when there's no such tab on screen (a full-screen player).
     */
    private fun tapHomeTab(pkg: String): Boolean {
        val root = rootInActiveWindow ?: return false
        if (root.packageName?.toString() != pkg) return false
        val bottom = resources.displayMetrics.heightPixels * 3 / 4
        val r = Rect()
        var named: AccessibilityNodeInfo? = null
        var bar: AccessibilityNodeInfo? = null
        val queue = ArrayDeque<AccessibilityNodeInfo>().apply { add(root) }
        var seen = 0
        while (queue.isNotEmpty() && seen++ < 600) {
            val node = queue.removeFirst()
            if (node.isVisibleToUser) {
                node.getBoundsInScreen(r)
                val label = (node.contentDescription ?: node.text)?.toString()?.trim()
                if (named == null && r.top >= bottom && label.equals("Home", ignoreCase = true)) named = node
                if (bar == null && node.viewIdResourceName?.endsWith(":id/pivot_bar") == true) bar = node
            }
            for (i in 0 until node.childCount) node.getChild(i)?.let { queue.add(it) }
        }
        val target = named ?: bar?.let { firstTab(it) } ?: return false
        var clickable: AccessibilityNodeInfo? = target
        while (clickable != null && !clickable.isClickable) clickable = clickable.parent
        val tapped = clickable?.performAction(AccessibilityNodeInfo.ACTION_CLICK) == true
        log("home tab ${if (tapped) "tapped" else "not tappable"}")
        return tapped
    }

    /** The leftmost visible clickable item inside YouTube's bottom bar. */
    private fun firstTab(bar: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        val r = Rect()
        var best: AccessibilityNodeInfo? = null
        var bestLeft = Int.MAX_VALUE
        val queue = ArrayDeque<AccessibilityNodeInfo>().apply { add(bar) }
        while (queue.isNotEmpty()) {
            val node = queue.removeFirst()
            if (node !== bar && node.isClickable && node.isVisibleToUser) {
                node.getBoundsInScreen(r)
                if (r.left < bestLeft) { bestLeft = r.left; best = node }
                continue
            }
            for (i in 0 until node.childCount) node.getChild(i)?.let { queue.add(it) }
        }
        return best
    }

    /** Whether [pkg]'s reels screen is in front (behind our lock). */
    private fun stillInReels(pkg: String): Boolean {
        val root = rootInActiveWindow ?: return false
        if (root.packageName?.toString() != pkg) return false
        val app = TargetApps.find(pkg) ?: return false
        val bounds = Rect()
        root.getBoundsInScreen(bounds)
        if (bounds.isEmpty) resources.displayMetrics.let { bounds.set(0, 0, it.widthPixels, it.heightPixels) }
        return ReelDetector.isReelPlayerShowing(root, app, bounds)
    }

    /** Still on the reel that reached the limit: it plays to the end, the next one is locked. */
    private fun finishingLastReel(): Boolean = curKey != null && curKey == lastCountedKey

    /** Shows the right lock if reels aren't allowed right now. Returns true when a lock is showing. */
    private fun showLockIfNeeded(): Boolean {
        val now = config.trustedNow()
        config.settleFocus(now)
        if (config.isFocusing(now)) {
            showFocusLock()
            return true
        }
        // The parent paused parent control: reels are still counted, but nothing is blocked.
        if (config.isParentPaused(now)) return false
        config.activeSchedule(now)?.let { s ->
            showScheduleLock(s)
            return true
        }
        endExpiredHardLock(now)
        // A budget Hard lock only makes sense while the budget is used up. Reels earned by walking or
        // focusing (or any extra) can raise the limit after the lock started: then the lock lifts.
        if (config.isHardLocked(now) && db.watchedCount(day) < config.allowanceToday()) {
            config.hardLockedUntil = 0
            db.insertUnlock(day, "hard_lifted_by_earned")
        }
        if (config.isHardLocked(now)) {
            showHardLock()
            return true
        }
        val watched = db.watchedCount(day)
        val allowance = config.allowanceToday()
        if (watched < allowance || finishingLastReel()) return enforceHourlyLimit(now) || enforceAppLimit(now)
        overlays.hideIntent()
        when (lockStyle()) {
            "firm" -> overlays.showFirmLock(
                watched, allowance, config.firmWaitLeft(FIRM_WAIT_SEC),
                onClose = { safe("lockClose") { goHome() } },
                onPlay = { playGame() },
                onAskReason = { askReason { reason -> config.firmReadyAt = 0; allowMore(5, "firm", reason) } },
            )
            "hard" -> {
                config.startHardLock(now)
                db.insertUnlock(day, "hard_start")
                showHardLock()
            }
            else -> overlays.showGentleLock(
                watched, allowance,
                onClose = { safe("lockClose") { goHome() } },
                onPlay = { playGame() },
                onMore = { safe("gentleMore") { allowMore(5, "gentle_plus5") } }.takeUnless { config.isManaged },
            )
        }
        return true
    }

    /**
     * The hourly limit. Whatever the lock style, it's a breathing break with no way to unlock more: the point
     * is a real pause. It lifts by itself when the next reel is allowed.
     */
    private fun enforceHourlyLimit(now: Long): Boolean {
        if (!config.hourlyEnabled) return false
        val perHour = config.hourlyPerHour
        val s = HourlyLimit.status(db.watchedTimes(day), now, perHour)
        if (s.used < perHour || finishingLastReel()) return false
        overlays.hideIntent()
        val time = DateFormat.getTimeFormat(this).format(Date(s.nextAt))
        overlays.showGentleLock(
            s.used, perHour,
            title = "Hourly limit reached",
            message = "You've watched ${s.used} reels in the last hour. Your limit is $perHour an hour. Next reel at $time.",
            onClose = { safe("lockClose") { goHome() } },
            onPlay = { playGame() },
            onMore = null,
        )
        main.removeCallbacks(hourlyLift)
        main.postDelayed(hourlyLift, (s.nextAt - now).coerceAtLeast(0) + 1000)
        return true
    }

    private val hourlyLift = Runnable { safe("hourlyLift") { if (overlays.isLockShowing && reelsPkg != null) recheckLock() } }

    /**
     * The lock style to show. On a parent-managed phone there's no way to unlock more, so Firm (whose point is
     * typing a reason for 5 more) becomes a Gentle breathing break without "5 more reels".
     */
    private fun lockStyle(): String = if (config.isManaged && config.lockMode == "firm") "gentle" else config.lockMode

    /** The app's own budget (e.g. Instagram 20), using the same lock style but only for that app. */
    private fun enforceAppLimit(now: Long): Boolean {
        val pkg = reelsPkg ?: return false
        val name = TargetApps.name(pkg)
        val until = config.appHardLockedUntil(pkg)
        if (until in 1..now) {
            config.setAppHardLockedUntil(pkg, 0)
            if (config.today(until - 1) == config.today(now)) config.addAppExtraToday(pkg, 5)
        }
        if (now < config.appHardLockedUntil(pkg)) {
            showAppHardLock(pkg, name)
            return true
        }
        val limit = config.appBudget(pkg) ?: return false
        val samePkgs = TargetApps.all.filter { it.name == name }.map { it.pkg }
        val appWatched = db.watchedCount(day, samePkgs)
        val appAllowance = limit + config.appExtraToday(pkg)
        if (appWatched < appAllowance || finishingLastReel()) return false
        overlays.hideIntent()
        when (lockStyle()) {
            "firm" -> overlays.showFirmLock(
                appWatched, appAllowance, config.firmWaitLeft(FIRM_WAIT_SEC), appName = name,
                onClose = { safe("lockClose") { goHome() } },
                onPlay = { playGame() },
                onAskReason = { askReason { reason -> config.firmReadyAt = 0; allowMoreInApp(pkg, 5, "app_firm", reason) } },
            )
            "hard" -> {
                config.startAppHardLock(pkg, now)
                db.insertUnlock(day, "app_hard_start", name)
                showAppHardLock(pkg, name)
            }
            else -> overlays.showGentleLock(
                appWatched, appAllowance, appName = name,
                onClose = { safe("lockClose") { goHome() } },
                onPlay = { playGame() },
                onMore = { safe("appGentle") { allowMoreInApp(pkg, 5, "app_gentle_plus5") } }.takeUnless { config.isManaged },
            )
        }
        return true
    }

    private fun showAppHardLock(pkg: String, name: String) {
        val until = config.appHardLockedUntil(pkg)
        val time = DateFormat.getTimeFormat(this).format(Date(until))
        val whenText = if (config.today(until - 1) == config.today()) "until $time" else "until $time tomorrow"
        overlays.showHardLock(
            "$name reels are locked",
            "You reached your $name limit. Its reels stay locked $whenText. Other apps, messages and stories still work.",
            config.emergencyLeft(),
            onClose = { safe("lockClose") { goHome() } },
            onPlay = { playGame() },
            onEmergency = {
                safe("appEmergency") {
                    config.useEmergency()
                    config.setAppHardLockedUntil(pkg, 0)
                    allowMoreInApp(pkg, EMERGENCY_REELS, "app_emergency")
                }
            }.takeUnless { config.isManaged },
        )
    }

    private fun allowMoreInApp(pkg: String, reels: Int, kind: String, reason: String? = null) {
        config.addAppExtraToday(pkg, reels)
        db.insertUnlock(day, kind, reason ?: TargetApps.name(pkg))
        resumeReel()
        CountBus.emit()
    }

    private fun showHardLock() {
        val until = config.hardLockedUntil
        val time = DateFormat.getTimeFormat(this).format(Date(until))
        val whenText = if (config.today(until - 1) == config.today()) "until $time" else "until $time tomorrow"
        overlays.showHardLock(
            "Reels are locked",
            "You reached your reel limit. Reels stay locked $whenText. Messages and stories still work.",
            config.emergencyLeft(),
            onClose = { safe("lockClose") { goHome() } },
            onPlay = { playGame() },
            onEmergency = {
                safe("emergency") {
                    config.useEmergency()
                    config.hardLockedUntil = 0
                    allowMore(EMERGENCY_REELS, "emergency")
                }
            }.takeUnless { config.isManaged },
        )
    }

    private fun showFocusLock() {
        overlays.hideIntent()
        val time = DateFormat.getTimeFormat(this).format(Date(config.focusUntil))
        overlays.showHardLock(
            "Focus time",
            "You're in a focus session until $time. Finish it to earn ${Config.REWARD_REELS} reels.",
            emergencyLeft = 0,
            onClose = { safe("lockClose") { goHome() } },
            onEmergency = null,
        )
    }

    private val focusEnd = Runnable {
        safe("focusEnd") {
            val earned = config.settleFocus()
            if (earned > 0) notifier.earned(earned, "focusing")
            if (overlays.isLockShowing && !config.isFocusing()) recheckLock()
            CountBus.emit()
        }
    }

    /** Wakes up when a focus session ends to give its reward, even if no reel app is open. */
    private fun scheduleFocusEnd() {
        main.removeCallbacks(focusEnd)
        val left = config.focusUntil - config.trustedNow()
        if (config.focusUntil > 0) main.postDelayed(focusEnd, left.coerceAtLeast(0) + 500)
    }

    // ---------------------------------------------------------------- steps

    private var stepListener: SensorEventListener? = null

    /** Listens to the phone's step counter while "Earn your reels" is on. Uses almost no battery. */
    private fun updateStepListener() {
        val sensors = getSystemService(SensorManager::class.java) ?: return
        val wanted = config.earnEnabled
        if (wanted && stepListener == null) {
            val sensor = sensors.getDefaultSensor(Sensor.TYPE_STEP_COUNTER) ?: return
            val listener = object : SensorEventListener {
                override fun onSensorChanged(event: SensorEvent) {
                    safe("steps") {
                        val earned = config.onStepCounter(event.values[0])
                        if (earned > 0) {
                            notifier.earned(earned, "walking")
                            if (reelsPkg != null && config.floatingCounter) overlays.updateCounter(db.watchedCount(day), config.allowanceToday())
                            BrainWidgetProvider.refresh(this@ReelCounterService)
                            if (overlays.isLockShowing) recheckLock()
                        }
                        CountBus.emit()
                    }
                }
                override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
            }
            sensors.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_NORMAL)
            stepListener = listener
        } else if (!wanted && stepListener != null) {
            sensors.unregisterListener(stepListener)
            stepListener = null
        }
    }

    private fun showScheduleLock(s: Config.ActiveSchedule) {
        overlays.hideIntent()
        val time = DateFormat.getTimeFormat(this).format(Date(s.until))
        overlays.showHardLock(
            "${s.name}: reels are off",
            "Your ${s.name.lowercase()} schedule blocks reels until $time. Messages and stories still work.",
            config.emergencyLeft(),
            onClose = { safe("lockClose") { goHome() } },
            onPlay = { playGame() },
            onEmergency = {
                safe("scheduleEmergency") {
                    config.useEmergency()
                    config.snoozeSchedule(s)
                    db.insertUnlock(day, "schedule_emergency", s.name)
                    resumeReel()
                    CountBus.emit()
                }
            }.takeUnless { config.isManaged },
        )
    }

    /** Earned reels may have lifted the limit: take the lock down and show it again only if still needed. */
    private fun recheckLock() {
        overlays.hideLock()
        if (reelsPkg != null) enforceLimits()
    }

    /** A 1 h / 3 h Hard lock that ended during the same day gives 5 more reels, then locks again at the new limit. */
    private fun endExpiredHardLock(now: Long) {
        val until = config.hardLockedUntil
        if (until == 0L || now < until) return
        config.hardLockedUntil = 0
        if (config.today(until - 1) == config.today(now)) allowMore(5, "hard_timeout")
    }

    private fun allowMore(reels: Int, kind: String, reason: String? = null) {
        config.addExtraToday(reels)
        db.insertUnlock(day, kind, reason)
        resumeReel()
        if (config.floatingCounter) overlays.updateCounter(db.watchedCount(day), config.allowanceToday())
        CountBus.emit()
    }

    // ---------------------------------------------------------------- Firm lock reason screen

    /** What "Unlock 5 reels" on the reason screen does (the whole budget or one app's). */
    private var onReason: ((String) -> Unit)? = null

    private fun askReason(onUnlock: (String) -> Unit) = safe("askReason") {
        onReason = onUnlock
        overlays.hideCounter() // it would sit on top of the reason screen
        startActivity(Intent(this, ReasonActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** The reason screen's answer: a reason that unlocks 5 reels. */
    fun reasonGiven(reason: String) = safe("reasonGiven") {
        onReason?.invoke(reason)
        onReason = null
        if (reelsPkg != null && config.floatingCounter) overlays.showCounter(db.watchedCount(day), config.allowanceToday())
    }

    /** "Close app" on the reason screen. */
    fun reasonClose() = safe("reasonClose") {
        onReason = null
        goHome()
    }

    /**
     * Back (or leaving) on the reason screen: forget the reels screen, so coming back to it locks it again
     * straight away instead of at the next check.
     */
    fun reasonDismissed() = safe("reasonDismissed") {
        onReason = null
        if (reelsPkg != null) leaveReels()
    }

    private fun goHome() {
        leaveOnPurpose()
        performGlobalAction(GLOBAL_ACTION_HOME)
    }

    /**
     * "Play Scroll Stopper instead" on a lock: leave the reels and open the game in Brain Bean. Nothing is
     * unlocked; a Firm lock's wait keeps running, as it's saved as a time.
     */
    private fun playGame() = safe("playGame") {
        leaveOnPurpose()
        overlays.hideCounter()
        startActivity(
            Intent(this, com.brainbean.app.MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                .putExtra(com.brainbean.app.MainActivity.EXTRA_ROUTE, "/game?from=lock"),
        )
    }

    /**
     * The counter was just switched on from the page Brain Bean opened: bring Brain Bean back to the front
     * (where the user was, e.g. the setup screen), instead of leaving them to press Back out of Settings.
     */
    private fun backToAppIfAsked() = safe("backToApp") {
        val prefs = getSharedPreferences(RETURN_PREFS, Context.MODE_PRIVATE)
        val askedAt = prefs.getLong(RETURN_AT, 0L)
        if (askedAt == 0L) return@safe
        prefs.edit().remove(RETURN_AT).apply()
        if (System.currentTimeMillis() - askedAt !in 0..RETURN_WINDOW_MS) return@safe
        openAppAgain(RETURN_TRIES)
    }

    /**
     * Brings Brain Bean to the front, and checks a moment later that it got there: Settings may still be closing
     * its "Allow" pop-up and cover it again (seen on Samsung phones). Tries again up to [tries] times.
     */
    private fun openAppAgain(tries: Int) {
        if (com.brainbean.app.MainActivity.inFront) return
        startActivity(
            Intent(this, com.brainbean.app.MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT),
        )
        if (tries > 1) main.postDelayed({ safe("backToApp") { openAppAgain(tries - 1) } }, RETURN_RETRY_MS)
    }

    /** The user left the reels (Home, "Close app", screen off): don't re-enter that app while it closes. */
    private fun leaveOnPurpose() {
        leftPkg = reelsPkg ?: leftPkg
        leftAt = System.currentTimeMillis()
        leaveReels()
    }

    /** The screen went off on a lock: go home as soon as the phone is unlocked. */
    private var homeOnUnlock = false

    /** When a lock (or the intent pause) was last taken down because the user left the reels. */
    private var lockLeftAt = 0L
    private var lockLeftPkg: String? = null

    /** Sends "pause" to whatever is playing, so the reel doesn't play out loud for a moment. */
    private fun pauseMedia() {
        try {
            val audio = getSystemService(android.media.AudioManager::class.java)
            audio.dispatchMediaKeyEvent(android.view.KeyEvent(android.view.KeyEvent.ACTION_DOWN, android.view.KeyEvent.KEYCODE_MEDIA_PAUSE))
            audio.dispatchMediaKeyEvent(android.view.KeyEvent(android.view.KeyEvent.ACTION_UP, android.view.KeyEvent.KEYCODE_MEDIA_PAUSE))
        } catch (_: Exception) {}
    }

    private var leftPkg: String? = null
    private var leftAt = 0L

    // ---------------------------------------------------------------- every second

    private var lastSaveCheck = 0L

    private fun onTick() {
        // Once a minute: anything changed and 30 minutes since the last save? Then save online.
        val nowMs = System.currentTimeMillis()
        // Not "60 s by the phone's clock": set back a day, that would stop these (and the clock check) for a day.
        if (nowMs - lastSaveCheck !in 0 until 60_000L) {
            lastSaveCheck = nowMs
            updateWatchedApps()
            TrustedClock.check(this)
            CountingCheck.alive(this)
            ParentAlerts.send(this)
            CloudBackup.backup(this)
            SquadSync.sync(this)
            ManagedSync.report(this)
        }
        val pkg = reelsPkg ?: return
        val now = System.currentTimeMillis()
        val activePkg = rootInActiveWindow?.packageName?.toString()
        if (activePkg != null && activePkg != pkg && activePkg != packageName) {
            if (!evalScheduled) { evalScheduled = true; main.post(evaluateRunnable) }
            return
        }
        // While a lock is up the reel app sends almost no events, so "no window" means the user left.
        val goneAfter = if (overlays.isLockShowing) 2000 else 8000
        if (activePkg == null && now - lastEventAt > goneAfter) {
            leaveReels()
            return
        }
        if (activePkg == packageName) return // our reason screen (Firm lock) is in front
        if (config.isPaused()) { leaveReels(); return }
        unsavedMs += 1000
        if (unsavedMs >= 5000) flushTime()
        // A schedule can start, or a Hard lock end, while the user is already watching reels.
        if (++ticksInReels % 30 == 0) enforceLimits()
    }

    private fun flushTime() {
        val pkg = reelsPkg
        if (unsavedMs > 0 && pkg != null && ::db.isInitialized) db.addTime(day, pkg, unsavedMs)
        unsavedMs = 0
    }

    private fun refreshDay() {
        val today = config.today()
        if (today != day) {
            flushTime()
            // A new day: the finished day's final numbers go to the backup.
            if (day.isNotEmpty()) {
                CloudBackup.backup(this, force = true)
                if (java.util.Calendar.getInstance().get(java.util.Calendar.DAY_OF_WEEK) == java.util.Calendar.MONDAY) notifier.receiptReady()
            }
            // Daily check-in with the squads, even on a day without reels: the squad clean-up only removes
            // people whose app hasn't checked in for 30 days, never someone who simply stopped watching.
            SquadSync.sync(this, force = true)
            ManagedSync.report(this, force = true)
            day = today
            counted.clear()
            recentReels.clear()
            counted.addAll(db.countedKeys(day))
        }
    }

    /** Called by the app after "Delete all data" or a restore, so in-memory state matches the database. */
    fun reload() {
        day = ""
        refreshDay()
        updateStepListener()
        scheduleFocusEnd()
        BrainWidgetProvider.refresh(this)
    }

    companion object {
        private const val INTENT_COOLDOWN_MS = 10 * 60 * 1000L
        private const val FIRM_WAIT_SEC = 60
        private const val LEAVE_GRACE_MS = 2500L
        /** After pressing Back behind a lock, how often to look whether the reels screen closed. */
        private const val CLOSE_CHECK_MS = 300L
        /** How long the reels may take to close after Back before Back is pressed again. */
        private const val CLOSE_WAIT_MS = 2000L
        /** Time for the lock to hand the Back button back to the reel app before pressing it. */
        private const val BACK_DELAY_MS = 150L
        /** How many of today's reels are remembered for the "same reel, different key" check. */
        private const val RECENT_REELS = 300
        private const val EMERGENCY_REELS = 10
        /** Time after the last scroll event before the screen is read (a swipe animation is ~300 ms). */
        private const val SETTLE_MS = 400L
        /** Extra time for the reel's text to load before the brain gives up waiting and closes its mouth. */
        private const val MOUTH_GRACE_MS = 1500L
        private const val TEXT_WAIT_MS = 3000L
        private const val SWIPE_TEXT_WAIT_MS = 1500L
        private const val MAX_FLOWN_PAST = 10
        /** After a swipe, how long to keep looking for the new reel before deciding the swipe bounced back. */
        private const val SWIPE_RECHECK_MS = 2500L
        /** Longest gap between a swipe and its reel's caption appearing that still counts from the swipe. */
        private const val MAX_TEXT_DELAY_MS = 4000L
        /** A text seen on this many different reels is treated as a button/label, not reel content. */
        private const val CHROME_MIN_REELS = 3

        private const val RETURN_PREFS = "bb_return"
        private const val RETURN_AT = "askedAt"
        /** How long after opening Settings switching the counter on still brings Brain Bean back. */
        private const val RETURN_WINDOW_MS = 10 * 60 * 1000L
        private const val RETURN_TRIES = 4
        private const val RETURN_RETRY_MS = 700L

        /** Brain Bean just opened the accessibility page: once the counter is on, come back to the app. */
        fun returnToAppWhenOn(ctx: Context) {
            ctx.getSharedPreferences(RETURN_PREFS, Context.MODE_PRIVATE).edit()
                .putLong(RETURN_AT, System.currentTimeMillis()).apply()
        }

        @Volatile var instance: ReelCounterService? = null
            private set
        @Volatile var lastEventAt = 0L
            private set
        /** Last error caught by [safe], shown in the Reliability Doctor to help fix counting bugs. */
        @Volatile var lastError: String? = null
            private set
        private const val TAG = "BrainBuddy"
    }
}
