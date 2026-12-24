package com.brainbean.app.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TrustedClockTest {
    private val day = 24 * 60 * 60_000L
    private val hour = 60 * 60_000L

    @Test
    fun clockMovedToTomorrow() {
        // Anchored at 10:00 (uptime 5,000 s). An hour later the clock says it's 11:00 tomorrow.
        val change = TrustedClock.measure(anchorWall = 10 * hour, anchorElapsed = 5_000_000, wall = 11 * hour + day, elapsed = 5_000_000 + hour, zoneChange = 0)
        assertEquals(day, change)
        assertTrue(TrustedClock.counts(change))
    }

    @Test
    fun clockMovedBackIsMeasuredToo() {
        val change = TrustedClock.measure(anchorWall = 10 * hour, anchorElapsed = 0, wall = 8 * hour, elapsed = 0, zoneChange = 0)
        assertEquals(-2 * hour, change)
        assertTrue(TrustedClock.counts(change))
    }

    @Test
    fun networkCorrectionIsIgnored() {
        val change = TrustedClock.measure(anchorWall = 10 * hour, anchorElapsed = 0, wall = 10 * hour + hour + 30_000, elapsed = hour, zoneChange = 0)
        assertEquals(30_000L, change)
        assertFalse(TrustedClock.counts(change))
    }

    @Test
    fun timeZoneJumpCountsEvenAfterARestart() {
        val change = TrustedClock.measure(anchorWall = null, anchorElapsed = 0, wall = 123, elapsed = 4, zoneChange = (10 * hour).toInt())
        assertEquals(10 * hour, change)
        assertTrue(TrustedClock.counts(change))
    }

    @Test
    fun pickingAnotherTimeZoneCounts() {
        val change = TrustedClock.zoneChange("Asia/Karachi", (5 * hour).toInt(), "Asia/Tokyo", (9 * hour).toInt())
        assertEquals((4 * hour).toInt(), change)
        assertTrue(TrustedClock.counts(change.toLong()))
    }

    @Test
    fun summerTimeInTheSameZoneIsNotATrick() {
        assertEquals(0, TrustedClock.zoneChange("Europe/London", 0, "Europe/London", hour.toInt()))
    }
}
