package com.brainbean.app.core

import org.junit.Assert.assertEquals
import org.junit.Test

class HourlyLimitTest {
    private val min = 60_000L
    private val hour = 60 * min

    /** [n] reels, one every [gap], starting at [from]. */
    private fun reels(n: Int, from: Long, gap: Long = 20_000L) = (0 until n).map { from + it * gap }

    @Test
    fun underTheLimitIsAllowed() {
        val now = 10 * hour
        val s = HourlyLimit.status(reels(29, now - 15 * min), now, 30)
        assertEquals(29, s.used)
        assertEquals(now, s.nextAt)
    }

    @Test
    fun aRollingHourBlocksTheClockHourTrick() {
        // 30 reels at 10:50–10:59, then at 11:01 still blocked: the hour is rolling, not the clock hour.
        val watched = reels(30, 10 * hour + 50 * min)
        val now = 11 * hour + 1 * min
        val s = HourlyLimit.status(watched, now, 30)
        assertEquals(30, s.used)
        // The first reel leaves the window an hour after it was watched.
        assertEquals(watched.first() + hour, s.nextAt)
    }

    @Test
    fun overTheLimitWaitsForEnoughReelsToLeave() {
        // 35 reels in the hour after lowering the limit to 30: six must leave before the next is allowed.
        val now = 10 * hour
        val watched = reels(35, now - 30 * min)
        val s = HourlyLimit.status(watched, now, 30)
        assertEquals(watched[5] + hour, s.nextAt)
        assertEquals(30 - 1, watched.count { it > s.nextAt - hour && it <= now })
    }

    @Test
    fun olderReelsDontCount() {
        val now = 10 * hour
        val s = HourlyLimit.status(reels(100, now - 3 * hour), now, 30)
        assertEquals(0, s.used)
        assertEquals(now, s.nextAt)
    }

    @Test
    fun theAutomaticLimitUsesSixteenWakingHours() {
        assertEquals(32, Config.effectiveHourly(0, 500))
        assertEquals(2, Config.effectiveHourly(0, 30))
        assertEquals(1, Config.effectiveHourly(0, 10))
        assertEquals(25, Config.effectiveHourly(25, 500))
    }
}
