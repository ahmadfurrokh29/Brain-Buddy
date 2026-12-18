package com.brainbean.app.core

/**
 * The hourly limit: at most [perHour] reels in any 60 minutes (a rolling hour, so 30 reels at 10:59 and
 * 30 more at 11:00 isn't possible).
 *
 * With [carry] on, reels not used earlier in the day are saved, up to one extra hour's worth: by the
 * start of the window the user "earned" perHour reels for every hour of the day so far, minus what they
 * watched before it. Extra reels from unlocks ([grants]) count for the hour after they were given.
 */
object HourlyLimit {
    private const val HOUR = Config.HOUR_MS

    data class Status(val used: Int, val allowance: Int, val nextAt: Long) {
        val blocked get() = used >= allowance
    }

    /**
     * [watched] are the times of today's watched reels; [dayStart] is when today began.
     * [Status.nextAt] is when the next reel is allowed (now, if one is allowed already).
     */
    fun status(
        watched: List<Long>, now: Long, perHour: Int, carry: Boolean, dayStart: Long,
        grants: List<Pair<Long, Int>> = emptyList(),
    ): Status {
        val (used, allowance) = at(watched, now, perHour, carry, dayStart, grants)
        if (used < allowance) return Status(used, allowance, now)
        // The lock always lifts within an hour: by then every reel has left the window. Check the moments a
        // reel leaves it, and every minute in between for reels saved up with carry-over.
        val candidates = (watched.filter { it > now - HOUR && it <= now }.map { it + HOUR } +
            (1..60).map { now + it * 60_000L }).sorted()
        val next = candidates.firstOrNull { t -> at(watched, t, perHour, carry, dayStart, grants).let { it.first < it.second } }
        return Status(used, allowance, next ?: now + HOUR)
    }

    /** Reels watched in the hour before [t], and how many that hour allows. */
    private fun at(
        watched: List<Long>, t: Long, perHour: Int, carry: Boolean, dayStart: Long, grants: List<Pair<Long, Int>>,
    ): Pair<Int, Int> {
        val windowStart = t - HOUR
        val used = watched.count { it > windowStart && it <= t }
        val extra = grants.filter { it.first <= t && t - it.first < HOUR }.sumOf { it.second }
        val saved = if (!carry) 0 else {
            val earned = perHour * (windowStart - dayStart).coerceAtLeast(0) / HOUR
            val before = watched.count { it in dayStart..windowStart }
            (earned - before).toInt().coerceIn(0, perHour)
        }
        return used to perHour + saved + extra
    }
}
