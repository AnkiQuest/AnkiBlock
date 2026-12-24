// SPDX-License-Identifier: AGPL-3.0-or-later

package org.ankiquest.ankiblock

import org.junit.Assert.assertEquals
import org.junit.Test

private val ANKIDROID = Installation(FlashcardApp.ANKIDROID, firstInstalledMs = 1)
private val ANKIQUEST = Installation(FlashcardApp.ANKIQUEST, firstInstalledMs = 2)
private val ANKIQUEST_AGAIN = ANKIQUEST.copy(firstInstalledMs = 3)

class PassiveStudyTrackerTest {

    private val prefs = FakePrefs()
    private val cards = FakeCards()
    private var tracker = PassiveStudyTracker(prefs, cards)

    /** The process was killed: only the preferences are left. */
    private fun restart() {
        tracker = PassiveStudyTracker(prefs, cards)
    }

    private fun poll(vararg deckIds: Long = longArrayOf(1)): Int =
        tracker.newReviews(cards.app ?: error("no app"), deckIds.toList())

    @Test
    fun `a review counts once`() {
        cards.set(ANKIDROID, "100:0", reps = 4)
        assertEquals(0, poll())

        cards.set(ANKIDROID, "100:0", reps = 5)

        assertEquals(1, poll())
        assertEquals(0, poll())
    }

    @Test
    fun `a reviewed card counts after it left the schedule, also after a restart`() {
        cards.set(ANKIDROID, "100:0", reps = 4)
        poll(1, 2)
        restart()
        cards.due.clear()
        assertEquals(0, poll(2, 1))

        cards.set(ANKIDROID, "100:0", reps = 5, due = false)

        assertEquals(1, poll(1, 2))
    }

    @Test
    fun `the same card key in another app is not a review`() {
        cards.set(ANKIDROID, "100:0", reps = 4)
        cards.set(ANKIQUEST, "100:0", reps = 5)
        poll()

        cards.app = ANKIQUEST

        assertEquals(0, poll())
    }

    @Test
    fun `the first answer after switching apps counts once`() {
        cards.set(ANKIDROID, "100:0", reps = 4)
        cards.set(ANKIQUEST, "100:0", reps = 4)
        poll()
        cards.app = ANKIQUEST
        assertEquals(0, poll())

        cards.set(ANKIQUEST, "100:0", reps = 5)

        assertEquals(1, poll())
        assertEquals(0, poll())
    }

    @Test
    fun `the same card key after installing the app again is not a review`() {
        cards.app = ANKIQUEST
        cards.set(ANKIQUEST, "100:0", reps = 4)
        cards.set(ANKIQUEST_AGAIN, "100:0", reps = 5)
        poll()

        cards.app = ANKIQUEST_AGAIN
        assertEquals(0, poll())

        cards.set(ANKIQUEST_AGAIN, "100:0", reps = 6)
        assertEquals(1, poll())
    }

    @Test
    fun `cards of a removed installation are not followed after a restart`() {
        cards.app = ANKIQUEST
        cards.set(ANKIQUEST, "200:0", reps = 1)
        poll()
        cards.app = ANKIQUEST_AGAIN
        cards.set(ANKIQUEST_AGAIN, "200:0", reps = 1, due = false)
        restart()
        poll()

        cards.set(ANKIQUEST_AGAIN, "200:0", reps = 2, due = false)

        assertEquals(0, poll())
    }

    @Test
    fun `cards of another app are not followed after a restart`() {
        cards.set(ANKIDROID, "200:0", reps = 1)
        poll()
        cards.app = ANKIQUEST
        cards.set(ANKIQUEST, "200:0", reps = 1, due = false)
        restart()
        poll()

        cards.set(ANKIQUEST, "200:0", reps = 2, due = false)

        assertEquals(0, poll())
    }

    @Test
    fun `card keys saved without an app are dropped`() {
        prefs.edit().putString(AppMonitorService.KEY_PASSIVE_CARD_KEYS, "200:0").apply()
        cards.set(ANKIDROID, "200:0", reps = 1, due = false)
        poll()

        cards.set(ANKIDROID, "200:0", reps = 2, due = false)

        assertEquals(0, poll())
    }

    @Test
    fun `cards of decks no longer chosen do not count`() {
        cards.set(ANKIDROID, "100:0", reps = 4, deckId = 1)
        cards.set(ANKIDROID, "200:0", reps = 4, deckId = 2)
        poll(1, 2)
        poll(1)

        cards.set(ANKIDROID, "100:0", reps = 5, deckId = 1)
        cards.set(ANKIDROID, "200:0", reps = 5, deckId = 2)

        assertEquals(1, poll(1))
    }

    @Test
    fun `nothing counts if the app changes while its cards are read`() {
        cards.set(ANKIDROID, "100:0", reps = 4)
        cards.set(ANKIQUEST, "100:0", reps = 5)
        poll()

        for (next in listOf(ANKIQUEST, ANKIDROID.copy(firstInstalledMs = 3), null)) {
            cards.app = ANKIDROID
            poll()
            cards.beforeRead = { cards.app = next }
            assertEquals(0, tracker.newReviews(ANKIDROID, listOf(1)))
            cards.beforeRead = {}
        }
        cards.app = ANKIDROID
        assertEquals(0, poll())
    }

    @Test
    fun `a card that could not be read at first is not a review`() {
        cards.set(ANKIDROID, "100:0", reps = 1)
        cards.readable = false
        poll()

        cards.readable = true

        assertEquals(0, poll())
    }

    @Test
    fun `switching apps keeps the totals of the day`() {
        cards.set(ANKIDROID, "100:0", reps = 4)
        poll()
        prefs.edit()
            .putInt(AppMonitorService.KEY_DAILY_REVIEWED, 7)
            .putInt(AppMonitorService.KEY_PASSIVE_CREDITED_TOTAL, 5)
            .putInt(AppMonitorService.KEY_PASSIVE_APPLIED_TO_DAILY, 5)
            .apply()

        cards.app = ANKIQUEST
        poll()

        assertEquals(7, prefs.getInt(AppMonitorService.KEY_DAILY_REVIEWED, 0))
        assertEquals(5, prefs.getInt(AppMonitorService.KEY_PASSIVE_CREDITED_TOTAL, 0))
        assertEquals(5, prefs.getInt(AppMonitorService.KEY_PASSIVE_APPLIED_TO_DAILY, 0))
    }
}

/** Two apps, each with its own cards under the same kind of key. */
private class FakeCards : CardSource {
    var app: Installation? = ANKIDROID
    var readable = true
    var beforeRead: () -> Unit = {}
    val due = mutableSetOf<Triple<Installation, Long, String>>()
    private val cards = mutableMapOf<Pair<Installation, String>, CardSnapshot>()

    fun set(app: Installation, key: String, reps: Int, deckId: Long = 1, due: Boolean = true) {
        cards[app to key] = CardSnapshot(reps, lapses = 0, type = CARD_TYPE_REVIEW, queue = 2, due = 0)
        if (due) {
            this.due += Triple(app, deckId, key)
        }
    }

    override fun installation() = app

    override fun scheduleCardKeys(deckId: Long, limit: Int): List<String> =
        due.filter { it.first == app && it.second == deckId }.map { it.third }.take(limit)

    override fun queryCard(noteId: Long, cardOrd: Int): CardSnapshot? {
        beforeRead()
        val current = app ?: return null
        return if (readable) cards[current to "$noteId:$cardOrd"] else null
    }
}
