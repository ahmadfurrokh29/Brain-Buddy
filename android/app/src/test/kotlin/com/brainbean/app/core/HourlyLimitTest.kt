package com.brainbean.app.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HourlyLimitTest {
    private val min = 60_000L
    private val hour = 60 * min
    private val dayStart = 0L

    /** [n] reels, one every [gap], starting at [from]. */
    private fun reels(n: Int, from: Long, gap: Long = 20_000L) = (0 until n).map { from + it * gap }

    @Test
    fun underTheLimitIsAllowed() {
        val now = 10 * hour
        val s = HourlyLimit.status(reels(29, now - 15 * min), now, 30, carry = false, dayStart = dayStart)
        assertFalse(s.blocked)
        assertEquals(now, s.nextAt)
    }

    @Test
    fun aRollingHourBlocksTheClockHourTrick() {
        // 30 reels at 10:50–10:59, then at 11:01 still blocked: the hour is rolling, not the clock hour.
        val watched = reels(30, 10 * hour + 50 * min)
        val now = 11 * hour + 1 * min
        val s = HourlyLimit.status(watched, now, 30, carry = false, dayStart = dayStart)
        assertTrue(s.blocked)
        // The first reel leaves the window an hour after it was watched.
        assertEquals(watched.first() + hour, s.nextAt)
    }

    @Test
    fun unusedReelsAreSavedUpToOneExtraHour() {
        // Nothing watched all morning: with carry-over the hour allows 30 + 30.
        val now = 10 * hour
        val watched = reels(45, now - 20 * min)
        assertTrue(HourlyLimit.status(watched, now, 30, carry = false, dayStart = dayStart).blocked)
        val s = HourlyLimit.status(watched, now, 30, carry = true, dayStart = dayStart)
        assertFalse(s.blocked)
        assertEquals(60, s.allowance)
    }

    @Test
    fun savedReelsAreUsedUp() {
        // Used 30 an hour since midnight: nothing saved.
        val watched = (0 until 10).flatMap { h -> reels(30, h * hour) }
        val now = 9 * hour + 30 * min
        val s = HourlyLimit.status(watched, now, 30, carry = true, dayStart = dayStart)
        assertEquals(30, s.allowance)
        assertTrue(s.blocked)
    }

    @Test
    fun unlocksGiveReelsForThisHourOnly() {
        val now = 10 * hour
        val watched = reels(30, now - 30 * min)
        val grants = listOf(now - 5 * min to 5)
        assertFalse(HourlyLimit.status(watched, now, 30, carry = false, dayStart = dayStart, grants = grants).blocked)
        // An hour after the unlock it no longer counts.
        val old = listOf(now - 61 * min to 5)
        assertTrue(HourlyLimit.status(watched, now, 30, carry = false, dayStart = dayStart, grants = old).blocked)
    }

    @Test
    fun theAutomaticLimitUsesSixteenWakingHours() {
        assertEquals(32, Config.effectiveHourly(0, 500))
        assertEquals(2, Config.effectiveHourly(0, 30))
        assertEquals(1, Config.effectiveHourly(0, 10))
        assertEquals(25, Config.effectiveHourly(25, 500))
    }
}
