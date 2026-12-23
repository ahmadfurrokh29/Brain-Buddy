package com.brainbean.app.service

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.provider.Settings
import com.brainbean.app.core.Config
import com.brainbean.app.core.ParentAlerts
import com.brainbean.app.core.TrustedClock

/**
 * On a phone a parent manages: once an hour, checks that reel counting is on. This runs on its own, not in
 * the counter, so it still runs when counting has been turned off. If it's off, the parent gets one alert
 * (not one an hour), and another only after counting has been back on.
 *
 * The counter also notices restarts it missed: Brain Bean doesn't run in safe mode, so a phone that went
 * through a restart Brain Bean never saw may have been in safe mode, with no counting.
 */
class CountingCheck : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        try { check(this) } catch (_: Exception) {}
        return false // done; any alert finishes sending in the background
    }

    override fun onStopJob(params: JobParameters) = false

    companion object {
        private const val JOB_ID = 46_201
        private const val HOUR_MS = 60 * 60_000L
        private const val PREFS = "bb_counting"

        private fun prefs(ctx: Context) = ctx.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        /** Starts the hourly check (it carries on after restarts). Safe to call often. */
        fun schedule(ctx: Context) {
            val js = ctx.getSystemService(JobScheduler::class.java) ?: return
            if (js.getPendingJob(JOB_ID) != null) return
            val job = JobInfo.Builder(JOB_ID, ComponentName(ctx, CountingCheck::class.java))
                .setPeriodic(HOUR_MS)
                .setPersisted(true)
                .build()
            try { js.schedule(job) } catch (_: Exception) {}
        }

        fun check(ctx: Context) {
            val config = Config(ctx)
            val p = prefs(ctx)
            if (!config.isGuarded()) {
                p.edit().remove("reported").remove("notRunningSeen").apply()
                return
            }
            val enabled = isEnabled(ctx)
            val running = ReelCounterService.instance != null
            if (enabled && running) {
                p.edit().remove("reported").remove("notRunningSeen").apply()
                return
            }
            if (p.getBoolean("reported", false)) return
            val reason = when {
                !enabled -> "switchedOff"
                // Switched on but not running: Android restarts it by itself after a crash, so only report it
                // when it's still not running an hour later.
                !p.getBoolean("notRunningSeen", false) -> {
                    p.edit().putBoolean("notRunningSeen", true).apply()
                    return
                }
                else -> "notRunning"
            }
            reportOff(ctx, reason)
        }

        /** Tells the parent counting is off: once, until it has been back on. */
        fun reportOff(ctx: Context, reason: String) {
            val p = prefs(ctx)
            if (p.getBoolean("reported", false)) return
            p.edit().putBoolean("reported", true).apply()
            val now = TrustedClock.realNow(ctx)
            ParentAlerts.queue(ctx, "off-$now", mapOf("type" to "countingOff", "reason" to reason, "atMs" to now))
        }

        /**
         * The child tried to open one of Brain Bean's protected pages ([page]). At most one alert per page every
         * 30 minutes: the alert id is the same within those 30 minutes, so repeats are dropped.
         */
        fun settingsBlocked(ctx: Context, page: String) {
            val now = TrustedClock.realNow(ctx)
            ParentAlerts.queue(
                ctx, "settings-$page-${now / (30 * 60_000L)}",
                mapOf("type" to "settings", "page" to page, "atMs" to now),
            )
        }

        /** Counting is running: the next time it's off is a new alert. */
        fun countingRunning(ctx: Context) = prefs(ctx).edit().remove("reported").remove("notRunningSeen").apply()

        /**
         * At the counter's start: if the phone went through a restart Brain Bean didn't see since it was last
         * running, it may have been in safe mode. [aliveAt] is the last minute the counter was known running.
         */
        fun checkMissedRestart(ctx: Context) {
            val p = prefs(ctx)
            val boot = bootCount(ctx)
            val lastBoot = p.getInt("boot", -1)
            val aliveAt = p.getLong("aliveAt", 0L)
            val config = Config(ctx)
            if (config.isGuarded() && boot >= 0 && lastBoot >= 0 && boot > lastBoot + 1 && aliveAt > 0) {
                val now = TrustedClock.realNow(ctx)
                ParentAlerts.queue(
                    ctx, "boot-$boot",
                    mapOf("type" to "countingOff", "reason" to "missedRestart", "atMs" to now, "fromMs" to aliveAt, "toMs" to now),
                )
            }
            p.edit().putInt("boot", boot).putLong("aliveAt", TrustedClock.realNow(ctx)).apply()
        }

        /** The counter is running now (called once a minute). */
        fun alive(ctx: Context) = prefs(ctx).edit().putLong("aliveAt", TrustedClock.realNow(ctx)).apply()

        private fun bootCount(ctx: Context) = try {
            Settings.Global.getInt(ctx.contentResolver, Settings.Global.BOOT_COUNT)
        } catch (_: Exception) {
            -1
        }

        /** Brain Bean's accessibility switch is on. */
        fun isEnabled(ctx: Context): Boolean {
            val list = Settings.Secure.getString(ctx.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
            val me = ComponentName(ctx, ReelCounterService::class.java)
            return list.split(':').any { ComponentName.unflattenFromString(it) == me }
        }
    }
}
