package com.brainbean.app.core

/**
 * The hourly limit: at most [perHour] reels in any 60 minutes (a rolling hour, so 30 reels at 10:59 and
 * 30 more at 11:00 isn't possible). There's no way to get more: the lock lifts as reels leave the hour.
 */
object HourlyLimit {
    private const val HOUR = Config.HOUR_MS

    data class Status(val used: Int, val nextAt: Long)

    /**
     * [watched] are the times of today's watched reels. Returns how many fall in the last hour and when the
     * next reel is allowed (now, if one is allowed already).
     */
    fun status(watched: List<Long>, now: Long, perHour: Int): Status {
        val inHour = watched.filter { it > now - HOUR && it <= now }.sorted()
        if (inHour.size < perHour) return Status(inHour.size, now)
        // The oldest reels leave the hour first; one fewer than the limit is needed to allow the next.
        return Status(inHour.size, inHour[inHour.size - perHour] + HOUR)
    }
}
