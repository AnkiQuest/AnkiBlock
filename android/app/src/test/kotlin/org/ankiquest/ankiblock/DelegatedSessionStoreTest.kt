// SPDX-License-Identifier: AGPL-3.0-or-later

package org.ankiquest.ankiblock

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private val ANKIDROID = Installation(FlashcardApp.ANKIDROID, firstInstalledMs = 1)
private val ANKIQUEST = Installation(FlashcardApp.ANKIQUEST, firstInstalledMs = 2)

class DelegatedSessionStoreTest {

    private val prefs = FakePrefs()

    /** A new store on the same preferences, as after the process was killed. */
    private fun store() = DelegatedSessionStore(prefs)

    private val session = DelegatedSessionStore.Session(
        packageName = "com.example.blocked",
        appName = "Blocked",
        deckId = 2,
        deckIds = listOf(2, 7),
        target = 10,
        seeded = 3,
    )

    private fun review(cards: Int) {
        prefs.edit().putInt(AppMonitorService.KEY_DELEGATED_LAST_REPS, cards).apply()
    }

    @Test
    fun `the same app resumes its session after a restart`() {
        assertTrue(store().start(ANKIDROID, session, nowMs = 1))
        review(4)

        val resumed = store().resumable(ANKIDROID, session.copy(deckIds = listOf(7, 2)))

        assertEquals(7, resumed?.completed)
        assertEquals(7, store().session(ANKIDROID)?.completed)
    }

    @Test
    fun `another app neither sees nor resumes the session after a restart`() {
        store().start(ANKIDROID, session, nowMs = 1)
        review(4)

        assertNull(store().session(ANKIQUEST))
        assertNull(store().resumable(ANKIQUEST, session))
        // With no app in use, the owner cannot be confirmed.
        assertNull(store().session(null))
        // Back to the owner before anything else started.
        assertNotNull(store().resumable(ANKIDROID, session))
    }

    @Test
    fun `the same app installed again neither sees nor resumes the session`() {
        store().start(ANKIQUEST, session, nowMs = 1)
        review(4)

        val again = ANKIQUEST.copy(firstInstalledMs = 3)

        assertNull(store().session(again))
        assertNull(store().resumable(again, session))
    }

    @Test
    fun `a session of another app replaces the old one and its progress`() {
        store().start(ANKIDROID, session, nowMs = 1)
        review(4)

        assertTrue(store().start(ANKIQUEST, session, nowMs = 2))

        assertEquals(3, store().session(ANKIQUEST)?.completed)
        assertNull(store().session(ANKIDROID))
    }

    @Test
    fun `other decks, target or destination start a new session`() {
        store().start(ANKIDROID, session, nowMs = 1)

        assertNull(store().resumable(ANKIDROID, session.copy(deckIds = listOf(2))))
        assertNull(store().resumable(ANKIDROID, session.copy(target = 11)))
        assertNull(store().resumable(ANKIDROID, session.copy(packageName = "com.example.other")))
    }

    @Test
    fun `a session or scope saved without an owner belongs to no app`() {
        prefs.edit()
            .putString(AppMonitorService.KEY_DELEGATED_PKG, session.packageName)
            .putInt(AppMonitorService.KEY_DELEGATED_TARGET, 10)
            .putInt(AppMonitorService.KEY_DELEGATED_SEEDED, 3)
            .putString(AppMonitorService.KEY_SCOPE_DECK_IDS, "2,7")
            .apply()

        for (source in listOf(ANKIDROID, ANKIQUEST)) {
            assertNull(store().session(source))
            assertEquals(emptyList<Long>(), store().scopeDeckIds(source))
        }
    }

    @Test
    fun `a session that cannot be saved is not left behind`() {
        store().start(ANKIDROID, session, nowMs = 1)
        prefs.failCommit = true

        assertFalse(store().start(ANKIQUEST, session, nowMs = 2))

        for (source in listOf(ANKIDROID, ANKIQUEST)) {
            assertNull(store().session(source))
        }
    }

    @Test
    fun `decks listed before a switch or reinstall do not replace the scope`() {
        val again = ANKIQUEST.copy(firstInstalledMs = 3)
        assertTrue(store().saveScope(again, again.key, listOf(7)))

        assertFalse(store().saveScope(again, ANKIQUEST.key, listOf(2)))
        assertFalse(store().saveScope(again, ANKIDROID.key, listOf(2)))
        assertFalse(store().saveScope(null, ANKIQUEST.key, listOf(2)))

        assertEquals(listOf(7L), store().scopeDeckIds(again))
    }

    @Test
    fun `without an app the scope is cleared`() {
        store().saveScope(ANKIDROID, ANKIDROID.key, listOf(2, 7))

        assertTrue(store().saveScope(ANKIDROID, null, listOf(2)))

        assertEquals(emptyList<Long>(), store().scopeDeckIds(ANKIDROID))
    }

    @Test
    fun `the scope is empty for another app or installation`() {
        assertTrue(store().saveScope(ANKIDROID, ANKIDROID.key, listOf(2, 7)))

        assertEquals(listOf(2L, 7L), store().scopeDeckIds(ANKIDROID))
        assertEquals(emptyList<Long>(), store().scopeDeckIds(ANKIQUEST))
        assertEquals(emptyList<Long>(), store().scopeDeckIds(ANKIDROID.copy(firstInstalledMs = 3)))
        assertEquals(emptyList<Long>(), store().scopeDeckIds(null))
    }
}
