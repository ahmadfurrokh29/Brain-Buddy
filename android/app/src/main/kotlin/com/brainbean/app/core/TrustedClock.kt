package com.brainbean.app.core

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.provider.Settings
import org.json.JSONArray
import org.json.JSONObject
import java.util.TimeZone
import kotlin.math.abs

/**
 * The time Brain Bean counts with. On a phone a parent manages, moving the phone's clock or time zone
 * (to start "tomorrow" early and get a fresh limit) is undone here: each change is measured against the
 * phone's uptime timer, which can't be set, and taken back off. The change is kept as a note for the parent.
 * On every other phone this is simply the phone's clock.
 */
object TrustedClock {
    private const val PREFS = "bb_clock"
    /** Smaller changes are the phone correcting its own clock from the network. */
    private const val MIN_CHANGE_MS = 2 * 60_000L

    private fun prefs(context: Context) = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun now(context: Context): Long = System.currentTimeMillis() - prefs(context).getLong("skew", 0L)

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
        val zoneChange = offset - p.getInt("offset", offset)
        val change = measure(
            anchorWall = if (sameBoot) p.getLong("wall", wall) else null, anchorElapsed = p.getLong("elapsed", 0L),
            wall = wall, elapsed = SystemClock.elapsedRealtime(), zoneChange = zoneChange,
        )
        if (counts(change)) {
            val skew = p.getLong("skew", 0L) + change
            val note = JSONObject().put("at", wall - skew).put("byMs", change).put("zone", zoneChange != 0)
            val notes = notes(context).put(note)
            // A child changing the clock over and over shouldn't fill the phone: the latest 20 are enough.
            while (notes.length() > 20) notes.remove(0)
            p.edit().putLong("skew", skew).putString("notes", notes.toString()).apply()
        }
        anchor(context)
    }

    /**
     * How far the local time jumped since the anchor: the clock's jump (what it shows minus what the uptime
     * timer says it should show) plus a time zone change. Without an anchor only the zone change is known.
     */
    fun measure(anchorWall: Long?, anchorElapsed: Long, wall: Long, elapsed: Long, zoneChange: Int): Long =
        (if (anchorWall != null) wall - (anchorWall + elapsed - anchorElapsed) else 0L) + zoneChange

    /** Big enough to be someone changing the clock, not the phone correcting itself. */
    fun counts(change: Long) = abs(change) >= MIN_CHANGE_MS

    /** Clock changes not yet sent to the parent (each: at, byMs, zone). */
    fun notes(context: Context): JSONArray = try {
        JSONArray(prefs(context).getString("notes", "[]"))
    } catch (_: Exception) {
        JSONArray()
    }

    fun clearNotes(context: Context) = prefs(context).edit().remove("notes").apply()

    /** Not managed any more (or signed out): back to the phone's own clock. */
    fun reset(context: Context) {
        prefs(context).edit().clear().apply()
        anchor(context)
    }

    /** Android tells apps about clock and time zone changes even when they aren't running. */
    class Receiver : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            try {
                onChanged(context)
                CountBus.emit()
            } catch (_: Exception) {}
        }
    }
}
