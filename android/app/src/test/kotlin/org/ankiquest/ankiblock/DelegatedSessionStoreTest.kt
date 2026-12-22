// SPDX-License-Identifier: AGPL-3.0-or-later

package org.ankiquest.ankiblock

import android.content.SharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private val ANKIDROID = FlashcardApp.ANKIDROID
private val ANKIQUEST = FlashcardApp.ANKIQUEST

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

        for (app in FlashcardApp.entries) {
            assertNull(store().session(app))
            assertEquals(emptyList<Long>(), store().scopeDeckIds(app))
        }
    }

    @Test
    fun `a session that cannot be saved is not left behind`() {
        store().start(ANKIDROID, session, nowMs = 1)
        prefs.failCommit = true

        assertFalse(store().start(ANKIQUEST, session, nowMs = 2))

        for (app in FlashcardApp.entries) {
            assertNull(store().session(app))
        }
    }

    @Test
    fun `the scope is empty for another app`() {
        store().saveScope(ANKIDROID, listOf(2, 7))

        assertEquals(listOf(2L, 7L), store().scopeDeckIds(ANKIDROID))
        assertEquals(emptyList<Long>(), store().scopeDeckIds(ANKIQUEST))
        assertEquals(emptyList<Long>(), store().scopeDeckIds(null))
    }
}

/** As on Android, a failed commit still changes the values in memory. */
private class FakePrefs : SharedPreferences {
    private val values = mutableMapOf<String, Any?>()
    var failCommit = false

    override fun getAll(): Map<String, *> = values
    override fun getString(key: String, defValue: String?) = values[key] as String? ?: defValue
    override fun getStringSet(key: String, defValues: Set<String>?): Set<String>? = error("not used")
    override fun getInt(key: String, defValue: Int) = values[key] as Int? ?: defValue
    override fun getLong(key: String, defValue: Long) = values[key] as Long? ?: defValue
    override fun getFloat(key: String, defValue: Float) = values[key] as Float? ?: defValue
    override fun getBoolean(key: String, defValue: Boolean) = values[key] as Boolean? ?: defValue
    override fun contains(key: String) = key in values
    override fun registerOnSharedPreferenceChangeListener(
        listener: SharedPreferences.OnSharedPreferenceChangeListener?,
    ) = Unit
    override fun unregisterOnSharedPreferenceChangeListener(
        listener: SharedPreferences.OnSharedPreferenceChangeListener?,
    ) = Unit

    override fun edit() = object : SharedPreferences.Editor {
        private val changes = mutableMapOf<String, Any?>()

        private fun put(key: String, value: Any?) = apply { changes[key] = value }

        override fun putString(key: String, value: String?) = put(key, value)
        override fun putStringSet(key: String, values: Set<String>?) = put(key, values)
        override fun putInt(key: String, value: Int) = put(key, value)
        override fun putLong(key: String, value: Long) = put(key, value)
        override fun putFloat(key: String, value: Float) = put(key, value)
        override fun putBoolean(key: String, value: Boolean) = put(key, value)
        override fun remove(key: String) = put(key, null)
        override fun clear() = apply { values.keys.forEach { changes[it] = null } }
        override fun commit(): Boolean {
            write()
            return !failCommit
        }
        override fun apply() = write()

        private fun write() {
            for ((key, value) in changes) {
                if (value == null) {
                    values.remove(key)
                } else {
                    values[key] = value
                }
            }
        }
    }
}
