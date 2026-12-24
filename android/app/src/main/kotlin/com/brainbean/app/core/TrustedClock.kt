package com.brainbean.app.core

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.provider.Settings
import java.util.TimeZone
import kotlin.math.abs

/**
 * The time Brain Bean counts with. On a phone a parent manages, moving the phone's clock or time zone
 * (to start "tomorrow" early and get a fresh limit) is undone here: each change is measured against the
 * phone's uptime timer, which can't be set, and taken back off. The parent gets an alert (see [ParentAlerts]).
 * On every other phone this is simply the phone's clock.
 */
object TrustedClock {
    private const val PREFS = "bb_clock"
    /** Smaller changes are the phone correcting its own clock from the network. */
    private const val MIN_CHANGE_MS = 2 * 60_000L

    private fun prefs(context: Context) = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun now(context: Context): Long = System.currentTimeMillis() - prefs(context).getLong("skew", 0L)

    /**
     * The real moment, for telling the parent when something happened. [now] also undoes time zone changes
     * (so the day doesn't start early), which would put alerts hours off on the parent's phone: only the clock
     * part is taken off here.
     */
    fun realNow(context: Context): Long {
        val p = prefs(context)
        return System.currentTimeMillis() - (p.getLong("skew", 0L) - p.getLong("zoneSkew", 0L))
    }

    private fun bootCount(context: Context) = try {
        Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT)
    } catch (_: Exception) {
        -1
    }

    /** Remembers where the clock stands, to measure the next change against. */
    fun anchor(context: Context) {
        val wall = System.currentTimeMillis()
        prefs(context).edit()
            .putLong("wall", wall)
            .putLong("elapsed", SystemClock.elapsedRealtime())
            .putInt("boot", bootCount(context))
            .putInt("offset", TimeZone.getDefault().getOffset(wall))
            .putString("zoneId", TimeZone.getDefault().id)
            .apply()
    }

    /** After a restart the uptime timer starts again from zero: measure from here. */
    fun anchorIfRestarted(context: Context) {
        val p = prefs(context)
        if (!p.contains("wall") || p.getInt("boot", -2) != bootCount(context)) anchor(context)
    }

    /** The phone's clock or time zone was changed. */
    fun onChanged(context: Context) {
        val p = prefs(context)
        if (!Config(context).isManaged) {
            reset(context)
            return
        }
        val wall = System.currentTimeMillis()
        val offset = TimeZone.getDefault().getOffset(wall)
        // Across a restart the clock jump can't be measured (the uptime timer started again); the zone still can.
        val sameBoot = p.contains("wall") && p.getInt("boot", -2) == bootCount(context)
        // Only picking another time zone counts. Summer time moving the same zone's clock is the phone's own doing.
        val zoneId = TimeZone.getDefault().id
        val zoneChange = zoneChange(p.getString("zoneId", zoneId)!!, p.getInt("offset", offset), zoneId, offset)
        val change = measure(
            anchorWall = if (sameBoot) p.getLong("wall", wall) else null, anchorElapsed = p.getLong("elapsed", 0L),
            wall = wall, elapsed = SystemClock.elapsedRealtime(), zoneChange = zoneChange,
        )
        if (counts(change)) {
            p.edit()
                .putLong("skew", p.getLong("skew", 0L) + change)
                .putLong("zoneSkew", p.getLong("zoneSkew", 0L) + zoneChange)
                .apply()
            val at = realNow(context)
            ParentAlerts.queue(
                context, "clock-$at",
                mapOf("type" to "clock", "atMs" to at, "byMs" to change, "zone" to (zoneChange != 0)),
            )
            // Right after the clock jumps the phone's connections can stall: try again shortly.
            ParentAlerts.sendSoon(context)
        }
        anchor(context)
    }

    /**
     * How far the local time jumped since the anchor: the clock's jump (what it shows minus what the uptime
     * timer says it should show) plus a time zone change. Without an anchor only the zone change is known.
     */
    fun measure(anchorWall: Long?, anchorElapsed: Long, wall: Long, elapsed: Long, zoneChange: Int): Long =
        (if (anchorWall != null) wall - (anchorWall + elapsed - anchorElapsed) else 0L) + zoneChange

    /** How far picking another time zone moved the local time; 0 when it's the same zone (summer time). */
    fun zoneChange(anchorZone: String, anchorOffset: Int, zone: String, offset: Int): Int =
        if (zone != anchorZone) offset - anchorOffset else 0

    /** Big enough to be someone changing the clock, not the phone correcting itself. */
    fun counts(change: Long) = abs(change) >= MIN_CHANGE_MS

    /** Not managed any more (or signed out): back to the phone's own clock. */
    fun reset(context: Context) {
        prefs(context).edit().clear().apply()
        anchor(context)
    }

    /**
     * Once a minute from the counter: catches a change even when Android's message about it didn't arrive
     * (some phones don't wake apps for it). Measuring again right after a change finds nothing new.
     */
    fun check(context: Context) {
        if (Config(context).isManaged) onChanged(context)
    }

    /** Android tells apps about clock and time zone changes (the counter also listens, and checks every minute). */
    class Receiver : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            try {
                onChanged(context)
                CountBus.emit()
            } catch (_: Exception) {}
        }
    }
}
