package com.brainbean.app.core

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

/** User settings. Stored natively so the counting service can read them even when the app UI is closed. */
class Config(context: Context) {
    private val app = context.applicationContext
    private val prefs: SharedPreferences = app.getSharedPreferences("bb_config", Context.MODE_PRIVATE)

    /** Apps to count. Until the user picks, only the supported apps that are installed on this phone. */
    var tracked: Set<String>
        get() = prefs.getStringSet(KEY_TRACKED, null) ?: installedTargets
        set(v) = prefs.edit().putStringSet(KEY_TRACKED, v).apply()

    // Worked out once: this is read on every screen change in the reel apps.
    /** The phone's time, with clock tricks undone on a phone a parent manages (see [TrustedClock]). */
    fun trustedNow() = TrustedClock.now(app)

    private val installedTargets by lazy { TargetApps.all.map { it.pkg }.filter(::isInstalled).toSet() }

    /**
     * Switches on supported apps installed since the last check (e.g. Reddit installed later). Apps that were
     * already installed keep the user's choice, so an app they switched off stays off.
     * Returns true if the list of tracked apps changed.
     */
    fun trackNewlyInstalledApps(): Boolean {
        val installedNow = TargetApps.all.map { it.pkg }.filter(::isInstalled).toSet()
        val seen = prefs.getStringSet(KEY_SEEN_INSTALLED, null)
        prefs.edit().putStringSet(KEY_SEEN_INSTALLED, installedNow).apply()
        if (seen == null) return false // first check: nothing to compare with yet
        val fresh = installedNow - seen
        if (fresh.isEmpty()) return false
        tracked = (prefs.getStringSet(KEY_TRACKED, null) ?: seen) + fresh
        return true
    }

    private fun isInstalled(pkg: String) = try {
        app.packageManager.getPackageInfo(pkg, 0)
        true
    } catch (_: Exception) {
        false
    }

    val budget get() = prefs.getInt("budget", 30)
    val dwellSec get() = prefs.getInt("dwellSec", 1)
    val showSkimmed get() = prefs.getBoolean("showSkimmed", true)
    val ignoreAds get() = prefs.getBoolean("ignoreAds", true)
    val dayStartHour get() = prefs.getInt("dayStartHour", 0)
    val floatingCounter get() = prefs.getBoolean("floatingCounter", true)
    /** The floating counter fades away a few seconds after each new reel or count. */
    val autoHideCounter get() = prefs.getBoolean("autoHideCounter", false)
    val intentPause get() = prefs.getBoolean("intentPause", false)
    val intentWaitSec get() = prefs.getInt("intentWaitSec", 3)
    val warn50 get() = prefs.getBoolean("warn50", false)
    val warn80 get() = prefs.getBoolean("warn80", true)
    val warn100 get() = prefs.getBoolean("warn100", true)
    val pausedUntil get() = prefs.getLong("pausedUntil", 0L)

    var lastIntentAt: Long
        get() = prefs.getLong("lastIntentAt", 0L)
        set(v) = prefs.edit().putLong("lastIntentAt", v).apply()

    // ---------------------------------------------------------------- lock styles

    /** What happens at the budget: "gentle" (breathing break), "firm" (wait + reason) or "hard" (locked). */
    val lockMode get() = prefs.getString("lockMode", "gentle") ?: "gentle"
    /** How long a Hard lock lasts: "1h", "3h" or "tomorrow". */
    val hardDuration get() = prefs.getString("hardDuration", "tomorrow") ?: "tomorrow"
    val emergencyPerWeek get() = prefs.getInt("emergencyPerWeek", 1)

    /**
     * When the current Firm-lock wait ends. Saved, so leaving the app or turning the screen off doesn't
     * restart the 60 seconds. Cleared after an unlock.
     */
    var firmReadyAt: Long
        get() = prefs.getLong("firmReadyAt", 0L)
        set(v) = prefs.edit().putLong("firmReadyAt", v).apply()

    /** Seconds left in the Firm-lock wait, starting it if none is running. */
    fun firmWaitLeft(waitSec: Int, now: Long = trustedNow()): Int {
        if (firmReadyAt == 0L) firmReadyAt = now + waitSec * 1000L
        return ((firmReadyAt - now + 999) / 1000).toInt().coerceAtLeast(0)
    }

    var hardLockedUntil: Long
        get() = prefs.getLong("hardLockedUntil", 0L)
        set(v) = prefs.edit().putLong("hardLockedUntil", v).apply()

    fun isHardLocked(now: Long = trustedNow()) = now < hardLockedUntil

    /** Starts a Hard lock now and returns when it ends. */
    fun startHardLock(now: Long = trustedNow()): Long {
        val until = when (hardDuration) {
            "1h" -> now + 60 * 60_000L
            "3h" -> now + 3 * 60 * 60_000L
            else -> nextDayStart(now)
        }
        hardLockedUntil = until
        return until
    }

    /** When the current "day" ends (respects a later day start for night owls). */
    fun nextDayStart(now: Long = trustedNow()): Long {
        val c = Calendar.getInstance().apply {
            timeInMillis = now
            set(Calendar.HOUR_OF_DAY, dayStartHour)
            set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }
        if (c.timeInMillis <= now) c.add(Calendar.DAY_OF_YEAR, 1)
        return c.timeInMillis
    }

    private fun weekKey(now: Long = trustedNow()): String {
        val c = Calendar.getInstance().apply { timeInMillis = now }
        return "${c.get(Calendar.YEAR)}-w${c.get(Calendar.WEEK_OF_YEAR)}"
    }

    // ---------------------------------------------------------------- hourly limit

    /** Spreads the daily budget over the day: at most [hourlyPerHour] reels in any 60 minutes. */
    val hourlyEnabled get() = prefs.getBoolean("hourlyEnabled", false)
    /** Reels an hour chosen by the user; 0 means automatic (the daily budget over 16 waking hours). */
    val hourlyLimit get() = prefs.getInt("hourlyLimit", 0)

    val hourlyPerHour get() = effectiveHourly(hourlyLimit, budget)

    /** Turning the hourly limit off or raising it is loosening, so it's refused during a lock. */
    private fun loosensHourly(k: Any?, v: Any?): Boolean = when (k) {
        "hourlyEnabled" -> hourlyEnabled && v == false
        "hourlyLimit" -> hourlyEnabled && effectiveHourly((v as Number).toInt(), budget) > hourlyPerHour
        else -> false
    }

    // ---------------------------------------------------------------- parent control

    /** The parent's name when a parent's phone manages this one's limits ("" when not managed). */
    val managedBy get() = prefs.getString("managedBy", "") ?: ""
    val managedByUid get() = prefs.getString("managedByUid", "") ?: ""
    val isManaged get() = managedByUid.isNotEmpty()

    /**
     * A parent linked this phone (or the link changed). On a newly managed phone tracking can't be paused and
     * every supported reel app installed is counted.
     */
    fun setManaged(parentUid: String, parentName: String) {
        val e = prefs.edit().putString("managedByUid", parentUid).putString("managedBy", parentName)
        val newly = !isManaged
        if (newly) e.putLong("pausedUntil", 0L).remove(KEY_TRACKED)
        e.apply()
        // From now on clock changes are measured (and undone) from here.
        if (newly) TrustedClock.reset(app)
    }

    /** The parent unlinked this phone: its rules stay as they are, but the child can change them again. */
    fun clearManaged() {
        prefs.edit().remove("managedByUid").remove("managedBy").remove("parentPausedUntil").apply()
        TrustedClock.reset(app)
    }

    /**
     * Until when the parent paused parent control (0 = not paused). While paused, no limit, schedule or lock
     * applies and Brain Bean's own settings pages open; reels are still counted.
     */
    var parentPausedUntil: Long
        get() = prefs.getLong("parentPausedUntil", 0L)
        set(v) = prefs.edit().putLong("parentPausedUntil", v).apply()

    fun isParentPaused(now: Long = trustedNow()) = isManaged && now < parentPausedUntil

    /** The rules apply: a parent manages this phone and hasn't paused it. */
    fun isGuarded(now: Long = trustedNow()) = isManaged && !isParentPaused(now)

    /** The parent's settings: written as they are, even during a lock (the parent decides). */
    fun applyFromParent(values: Map<*, *>) = apply(values.filterKeys { it in PARENT_KEYS }, fromParent = true)

    /**
     * The settings a parent sets, as the parent's phone sees them, plus the reel apps on this phone (all of them
     * are counted once it's managed), for the parent's per-app budgets.
     */
    fun parentMap(): Map<String, Any> = toMap().filterKeys { it in PARENT_KEYS } + mapOf(
        KEY_TRACKED to installedTargets.toList(),
        // Read only, for the parent's "Pause for the rest of today" (the child's day can start after midnight).
        "dayStartHour" to dayStartHour,
    )

    // ---------------------------------------------------------------- per-app budgets

    /** Optional limits for single apps, e.g. {"com.instagram.android": 20}. Stored as JSON. */
    val appBudgetsJson get() = prefs.getString("appBudgets", "{}") ?: "{}"

    fun appBudget(pkg: String): Int? {
        val o = try { JSONObject(appBudgetsJson) } catch (_: Exception) { return null }
        // TikTok has two package names; a budget set for either applies to both.
        val name = TargetApps.name(pkg)
        val key = o.keys().asSequence().firstOrNull { it == pkg || TargetApps.name(it) == name } ?: return null
        return o.optInt(key).takeIf { it > 0 }
    }

    fun appExtraToday(pkg: String): Int = prefs.getInt("extra_${pkg}_" + today(), 0)
    fun addAppExtraToday(pkg: String, n: Int) = prefs.edit().putInt("extra_${pkg}_" + today(), appExtraToday(pkg) + n).apply()

    fun appHardLockedUntil(pkg: String) = prefs.getLong("hardLockedUntil_$pkg", 0L)
    fun setAppHardLockedUntil(pkg: String, until: Long) = prefs.edit().putLong("hardLockedUntil_$pkg", until).apply()

    /** A Hard lock for one app, ending like a normal Hard lock. */
    fun startAppHardLock(pkg: String, now: Long = trustedNow()): Long {
        val until = when (hardDuration) {
            "1h" -> now + 60 * 60_000L
            "3h" -> now + 3 * 60 * 60_000L
            else -> nextDayStart(now)
        }
        setAppHardLockedUntil(pkg, until)
        return until
    }

    /** Raising or removing an app's budget is loosening, so it's refused during a lock. */
    private fun loosensAppBudgets(newJson: String): Boolean {
        val old = try { JSONObject(appBudgetsJson) } catch (_: Exception) { JSONObject() }
        val new = try { JSONObject(newJson) } catch (_: Exception) { return true }
        for (key in old.keys()) {
            val before = old.optInt(key)
            val after = new.optInt(key, 0)
            if (before > 0 && (after == 0 || after > before)) return true
        }
        return false
    }

    // ---------------------------------------------------------------- schedules

    /**
     * Times when reels are blocked, e.g. Bedtime 23:00–07:00. Stored as JSON:
     * [{"id","name","start":minutes,"end":minutes,"days":[1..7 Mon..Sun],"enabled"}]
     */
    val schedulesJson get() = prefs.getString("schedules", "[]") ?: "[]"

    data class ActiveSchedule(val id: String, val name: String, val until: Long)

    /** The schedule blocking reels right now, unless the user spent an emergency unlock on it. */
    fun activeSchedule(now: Long = trustedNow()): ActiveSchedule? {
        val list = try { JSONArray(schedulesJson) } catch (_: Exception) { return null }
        val c = Calendar.getInstance().apply { timeInMillis = now }
        val minute = c.get(Calendar.HOUR_OF_DAY) * 60 + c.get(Calendar.MINUTE)
        val today = isoDay(c)
        val yesterday = if (today == 1) 7 else today - 1
        for (i in 0 until list.length()) {
            val s = list.getJSONObject(i)
            if (!s.optBoolean("enabled", true)) continue
            val start = s.getInt("start"); val end = s.getInt("end")
            val days = s.getJSONArray("days").let { d -> (0 until d.length()).map { d.getInt(it) }.toSet() }
            val active: Boolean
            val endsAt = Calendar.getInstance().apply {
                timeInMillis = now
                set(Calendar.HOUR_OF_DAY, end / 60); set(Calendar.MINUTE, end % 60)
                set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
            }
            if (start < end) {
                active = today in days && minute in start until end
            } else { // overnight, e.g. 23:00–07:00
                active = (minute >= start && today in days) || (minute < end && yesterday in days)
                if (minute >= start) endsAt.add(Calendar.DAY_OF_YEAR, 1)
            }
            if (!active) continue
            val id = s.getString("id")
            if (prefs.getLong("snoozed_$id", 0L) >= endsAt.timeInMillis) continue
            return ActiveSchedule(id, s.optString("name", "Schedule"), endsAt.timeInMillis)
        }
        return null
    }

    /** Emergency unlock for a schedule: lets reels through until this run of the schedule ends. */
    fun snoozeSchedule(s: ActiveSchedule) = prefs.edit().putLong("snoozed_${s.id}", s.until).apply()

    private fun isoDay(c: Calendar) = (c.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1 // Mon=1 … Sun=7

    /** While a schedule runs it must stay in the list, switched on, with the same times and days. */
    private fun keepsActiveSchedule(newJson: String): Boolean {
        val active = activeSchedule() ?: return true
        val old = JSONArray(schedulesJson)
        val before = (0 until old.length()).map { old.getJSONObject(it) }.firstOrNull { it.getString("id") == active.id } ?: return true
        val list = try { JSONArray(newJson) } catch (_: Exception) { return false }
        val after = (0 until list.length()).map { list.getJSONObject(it) }.firstOrNull { it.getString("id") == active.id } ?: return false
        return after.optBoolean("enabled", true) &&
            after.getInt("start") == before.getInt("start") &&
            after.getInt("end") == before.getInt("end") &&
            after.getJSONArray("days").toString() == before.getJSONArray("days").toString()
    }

    fun emergencyLeft(): Int = (emergencyPerWeek - prefs.getInt("emergencyUsed_" + weekKey(), 0)).coerceAtLeast(0)
    fun useEmergency() {
        val key = "emergencyUsed_" + weekKey()
        prefs.edit().putInt(key, prefs.getInt(key, 0) + 1).apply()
    }

    // ---------------------------------------------------------------- saving online

    /** When something worth saving online last changed: a setting, a counted reel, game records or badges. */
    var changedAt: Long
        get() = prefs.getLong("changedAt", 0L)
        set(v) = prefs.edit().putLong("changedAt", v).apply()

    /** When the last successful cloud save started. */
    var savedAt: Long
        get() = prefs.getLong("savedAt", 0L)
        set(v) = prefs.edit().putLong("savedAt", v).apply()

    fun markChanged() { changedAt = System.currentTimeMillis() }
    val needsSave get() = changedAt > savedAt

    /** Game records and seen badges from the app (JSON), saved online with the settings for a new phone. */
    val appData get() = prefs.getString("appData", "") ?: ""

    /** Last day already uploaded; days after it (and it, since it may have grown) are uploaded next time. */
    var lastBackupDay: String
        get() = prefs.getString("lastBackupDay", "") ?: ""
        set(v) = prefs.edit().putString("lastBackupDay", v).apply()

    /** The account [lastBackupDay] belongs to. Another account on this phone starts again from the first day. */
    var lastBackupUid: String
        get() = prefs.getString("lastBackupUid", "") ?: ""
        set(v) = prefs.edit().putString("lastBackupUid", v).apply()

    /**
     * The account whose cloud settings this phone may overwrite. Until then only reel history is backed up,
     * so a fresh phone's default settings can't replace the user's real ones before they restore them.
     */
    var settingsSettledUid: String
        get() = prefs.getString("settingsSettledUid", "") ?: ""
        set(v) = prefs.edit().putString("settingsSettledUid", v).apply()

    /** Squads the signed-in user belongs to; the counter syncs counts to each. */
    val squadIds: List<String> get() = prefs.getStringSet("squadIds", emptySet())!!.toList()

    fun isTracked(pkg: String) = pkg in tracked
    fun isPaused(now: Long = trustedNow()) = now < pausedUntil

    fun today(now: Long = trustedNow()) = dayKey(now, dayStartHour)

    /** Extra reels the user allowed themselves today with "5 more reels". */
    fun extraToday(): Int = prefs.getInt("extra_" + today(), 0)
    fun addExtraToday(n: Int) = prefs.edit().putInt("extra_" + today(), extraToday() + n).apply()
    fun allowanceToday() = budget + extraToday() + earnedToday()

    // ---------------------------------------------------------------- earn your reels

    val earnEnabled get() = prefs.getBoolean("earnEnabled", false)
    val stepsPerReward get() = prefs.getInt("stepsPerReward", 1000)
    val focusMinutes get() = prefs.getInt("focusMinutes", 25)
    val maxEarnPerDay get() = prefs.getInt("maxEarnPerDay", 30)

    fun earnedToday(): Int = prefs.getInt("earned_" + today(), 0)
    fun stepsToday(): Int = prefs.getInt("steps_" + today(), 0)

    /** Adds earned reels, capped at [maxEarnPerDay]. Returns how many were actually added. */
    private fun earn(reels: Int): Int {
        val add = reels.coerceAtMost(maxEarnPerDay - earnedToday()).coerceAtLeast(0)
        if (add > 0) prefs.edit().putInt("earned_" + today(), earnedToday() + add).apply()
        return add
    }

    /**
     * Feeds the phone's step counter (total steps since the phone started). Returns reels earned now.
     * The counter resets when the phone restarts, so only the increase since the last reading is used.
     */
    fun onStepCounter(total: Float): Int {
        val last = prefs.getFloat("lastStepCounter", -1f)
        prefs.edit().putFloat("lastStepCounter", total).apply()
        if (last < 0 || !earnEnabled) return 0
        val delta = if (total >= last) (total - last).toInt() else total.toInt()
        if (delta <= 0) return 0
        val steps = stepsToday() + delta
        prefs.edit().putInt("steps_" + today(), steps).apply()
        val given = prefs.getInt("stepRewards_" + today(), 0)
        val due = steps / stepsPerReward
        if (due <= given) return 0
        prefs.edit().putInt("stepRewards_" + today(), due).apply()
        return earn((due - given) * REWARD_REELS)
    }

    var focusUntil: Long
        get() = prefs.getLong("focusUntil", 0L)
        set(v) = prefs.edit().putLong("focusUntil", v).apply()

    fun isFocusing(now: Long = trustedNow()) = now < focusUntil

    fun startFocus(minutes: Int = focusMinutes) { focusUntil = trustedNow() + minutes * 60_000L }

    /** Giving up early earns nothing. */
    fun cancelFocus() { focusUntil = 0 }

    /** If a focus session has finished, grants its reward once. Returns reels earned. */
    fun settleFocus(now: Long = trustedNow()): Int {
        val until = focusUntil
        if (until == 0L || now < until) return 0
        focusUntil = 0
        return if (earnEnabled) earn(REWARD_REELS) else 0
    }

    /** Returns true only the first time a warning level is reached on a given day. */
    fun markWarned(level: Int): Boolean {
        val key = "warned${level}_" + today()
        if (prefs.getBoolean(key, false)) return false
        prefs.edit().putBoolean(key, true).apply()
        return true
    }

    fun toMap(): Map<String, Any> = mapOf(
        KEY_TRACKED to tracked.toList(),
        "budget" to budget,
        "dwellSec" to dwellSec,
        "showSkimmed" to showSkimmed,
        "ignoreAds" to ignoreAds,
        "dayStartHour" to dayStartHour,
        "floatingCounter" to floatingCounter,
        "autoHideCounter" to autoHideCounter,
        "intentPause" to intentPause,
        "intentWaitSec" to intentWaitSec,
        "warn50" to warn50,
        "warn80" to warn80,
        "warn100" to warn100,
        "pausedUntil" to pausedUntil,
        "extraToday" to extraToday(),
        "today" to today(),
        "lockMode" to lockMode,
        "hardDuration" to hardDuration,
        "emergencyPerWeek" to emergencyPerWeek,
        "emergencyLeft" to emergencyLeft(),
        "hardLockedUntil" to hardLockedUntil,
        "earnEnabled" to earnEnabled,
        "stepsPerReward" to stepsPerReward,
        "focusMinutes" to focusMinutes,
        "maxEarnPerDay" to maxEarnPerDay,
        "earnedToday" to earnedToday(),
        "stepsToday" to stepsToday(),
        "focusUntil" to focusUntil,
        "rewardReels" to REWARD_REELS,
        "schedules" to schedulesJson,
        "appBudgets" to appBudgetsJson,
        "hourlyEnabled" to hourlyEnabled,
        "hourlyLimit" to hourlyLimit,
        "managedBy" to managedBy,
        "parentPausedUntil" to if (isParentPaused()) parentPausedUntil else 0L,
        "appData" to appData,
        "activeSchedule" to (activeSchedule()?.let { mapOf("id" to it.id, "name" to it.name, "until" to it.until) } ?: emptyMap<String, Any>()),
    )

    /**
     * Applies a partial update coming from Flutter. Unknown keys are ignored.
     * During an active Hard lock, changes that would loosen it are refused here, not just hidden in the UI.
     */
    fun apply(values: Map<*, *>, fromParent: Boolean = false) {
        val before = prefs.all.toMap()
        applyValues(values, fromParent)
        // Only a real change needs saving online (the app re-sends unchanged values often).
        if (prefs.all != before) markChanged()
    }

    private fun applyValues(values: Map<*, *>, fromParent: Boolean) {
        val locked = !fromParent && (isHardLocked() || activeSchedule() != null)
        val e = prefs.edit()
        for ((k, v) in values) {
            // On a managed phone only the parent changes the rules and what gets counted.
            if (!fromParent && isManaged && k in CHILD_LOCKED_KEYS) continue
            if (locked) {
                when (k) {
                    "budget" -> if ((v as Number).toInt() > budget) continue
                    "lockMode" -> if (v != "hard") continue
                    "hardDuration", "pausedUntil" -> continue
                    "emergencyPerWeek" -> if ((v as Number).toInt() > emergencyPerWeek) continue
                    "appBudgets" -> if (loosensAppBudgets(v as String)) continue
                    "hourlyEnabled", "hourlyLimit" -> if (loosensHourly(k, v)) continue
                }
            }
            when (k) {
                KEY_TRACKED -> e.putStringSet(KEY_TRACKED, (v as List<*>).map { it.toString() }.toSet())
                "budget", "dwellSec", "dayStartHour", "intentWaitSec", "emergencyPerWeek",
                "stepsPerReward", "focusMinutes", "maxEarnPerDay", "hourlyLimit" -> e.putInt(k as String, (v as Number).toInt())
                "earnEnabled", "hourlyEnabled" -> e.putBoolean(k as String, v as Boolean)
                "lockMode", "hardDuration" -> e.putString(k as String, v as String)
                "schedules" -> (v as String).let { if (fromParent || keepsActiveSchedule(it)) e.putString("schedules", it) }
                "appBudgets" -> e.putString("appBudgets", v as String)
                "appData" -> e.putString("appData", v as String)
                "squadIds" -> e.putStringSet("squadIds", (v as List<*>).map { it.toString() }.toSet())
                "showSkimmed", "ignoreAds", "floatingCounter", "autoHideCounter", "intentPause", "warn50", "warn80", "warn100" ->
                    e.putBoolean(k as String, v as Boolean)
                "pausedUntil" -> e.putLong("pausedUntil", (v as Number).toLong())
            }
        }
        e.apply()
    }

    fun clear() = prefs.edit().clear().apply()

    companion object {
        private const val KEY_TRACKED = "tracked"
        /** Supported apps that were installed at the last check, to spot newly installed ones. */
        private const val KEY_SEEN_INSTALLED = "seenInstalled"
        /** Reels earned per 1,000 steps (or per [stepsPerReward]) and per finished focus session. */
        const val REWARD_REELS = 10

        const val HOUR_MS = 60 * 60_000L

        /** Settings a parent's phone sets on a managed phone. */
        val PARENT_KEYS = setOf(
            "budget", "hourlyEnabled", "hourlyLimit", "lockMode", "hardDuration", "schedules", "appBudgets",
            "earnEnabled", "stepsPerReward", "focusMinutes", "maxEarnPerDay", "intentPause", "intentWaitSec",
            "warn50", "warn80", "warn100",
        )

        /** Settings the child can't change on a managed phone: the parent's, plus what decides what's counted. */
        val CHILD_LOCKED_KEYS = PARENT_KEYS + setOf(KEY_TRACKED, "dwellSec", "showSkimmed", "ignoreAds", "dayStartHour", "pausedUntil", "emergencyPerWeek")

        /** The automatic hourly limit spreads the daily budget over 16 waking hours. */
        fun effectiveHourly(chosen: Int, budget: Int) = if (chosen > 0) chosen else maxOf(1, (budget + 15) / 16)

        /** The "day" a moment belongs to. A day can start later than midnight for night owls. */
        fun dayKey(ts: Long, dayStartHour: Int): String {
            val c = Calendar.getInstance().apply {
                timeInMillis = ts
                add(Calendar.HOUR_OF_DAY, -dayStartHour)
            }
            return SimpleDateFormat("yyyy-MM-dd", Locale.US).format(c.time)
        }
    }
}
