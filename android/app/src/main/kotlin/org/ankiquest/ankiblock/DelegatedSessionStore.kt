// SPDX-License-Identifier: AGPL-3.0-or-later

package org.ankiquest.ankiblock

import android.content.SharedPreferences

/**
 * The study scope and the delegated session in SharedPreferences, each with
 * the installed flashcard app it belongs to. Deck and card IDs mean nothing in
 * another app, nor after the same app was removed and installed again, so
 * nothing is read back for any other owner. Data saved without one belongs to none.
 */
class DelegatedSessionStore(private val prefs: SharedPreferences) {

    data class Session(
        val packageName: String,
        val appName: String,
        val deckId: Long,
        val deckIds: List<Long>,
        val target: Int,
        val seeded: Int,
        val reviewed: Int = 0,
    ) {
        val completed: Int
            get() = (seeded + reviewed).coerceAtMost(target)
    }

    /**
     * Saves [deckIds], listed from the installation with the key [listedFrom]. Returns false and keeps the
     * saved scope if that isn't [source], the one in use now. A null [listedFrom] clears the scope.
     */
    fun saveScope(source: Installation?, listedFrom: String?, deckIds: List<Long>): Boolean {
        if (listedFrom == null) {
            saveScope(null, emptyList())
            return true
        }
        if (source?.key != listedFrom) {
            return false
        }
        saveScope(source, deckIds)
        return true
    }

    private fun saveScope(source: Installation?, deckIds: List<Long>) {
        prefs.edit()
            .putString(KEY_SCOPE_APP, source?.key)
            .putString(AppMonitorService.KEY_SCOPE_DECK_IDS, deckIds.joinToString(","))
            .apply()
    }

    /** Decks in scope for [source]; empty if the saved scope belongs to another one. */
    fun scopeDeckIds(source: Installation?): List<Long> {
        if (!owns(source, KEY_SCOPE_APP)) {
            return emptyList()
        }
        return AppMonitorService.parseScopeDeckIds(
            prefs.getString(AppMonitorService.KEY_SCOPE_DECK_IDS, null),
        )
    }

    /** The session in progress, if it belongs to [source]. */
    fun session(source: Installation?): Session? {
        val pkg = prefs.getString(AppMonitorService.KEY_DELEGATED_PKG, null)
        if (pkg.isNullOrBlank() || !owns(source, KEY_DELEGATED_APP)) {
            return null
        }
        return Session(
            packageName = pkg,
            appName = prefs.getString(AppMonitorService.KEY_DELEGATED_APP_NAME, pkg) ?: pkg,
            deckId = prefs.getLong(AppMonitorService.KEY_DELEGATED_DECK_ID, -1L),
            deckIds = AppMonitorService.parseScopeDeckIds(
                prefs.getString(AppMonitorService.KEY_DELEGATED_DECK_IDS, null),
            ),
            target = prefs.getInt(AppMonitorService.KEY_DELEGATED_TARGET, 0).coerceAtLeast(1),
            seeded = prefs.getInt(AppMonitorService.KEY_DELEGATED_SEEDED, 0).coerceAtLeast(0),
            reviewed = prefs.getInt(AppMonitorService.KEY_DELEGATED_LAST_REPS, 0).coerceAtLeast(0),
        )
    }

    /** The session to continue instead of starting [wanted]: same installation, destination, target and decks. */
    fun resumable(source: Installation, wanted: Session): Session? {
        val existing = session(source) ?: return null
        val same = existing.packageName == wanted.packageName &&
            existing.target == wanted.target &&
            existing.deckIds.toSet() == wanted.deckIds.toSet()
        if (!same || existing.completed == 0 || existing.completed >= existing.target) {
            return null
        }
        return existing
    }

    /** Replaces the session. If it cannot be saved, no session is left and this returns false. */
    fun start(source: Installation, session: Session, nowMs: Long): Boolean {
        val saved = prefs.edit()
            .putString(KEY_DELEGATED_APP, source.key)
            .putString(AppMonitorService.KEY_DELEGATED_PKG, session.packageName)
            .putString(AppMonitorService.KEY_DELEGATED_APP_NAME, session.appName)
            .putLong(AppMonitorService.KEY_DELEGATED_DECK_ID, session.deckId)
            .putString(AppMonitorService.KEY_DELEGATED_DECK_IDS, session.deckIds.joinToString(","))
            .putInt(AppMonitorService.KEY_DELEGATED_TARGET, session.target)
            .putInt(AppMonitorService.KEY_DELEGATED_SEEDED, session.seeded)
            .putInt(AppMonitorService.KEY_DELEGATED_LAST_REPS, 0)
            .putInt(AppMonitorService.KEY_DELEGATED_COMPLETE_STREAK, 0)
            .putLong(AppMonitorService.KEY_DELEGATED_STARTED_AT, nowMs)
            .remove(AppMonitorService.KEY_DELEGATED_CARD_KEYS)
            .remove(AppMonitorService.KEY_DELEGATED_BASELINE)
            .remove(AppMonitorService.KEY_DELEGATED_TRACKERS)
            .commit()
        if (!saved) {
            clear()
        }
        return saved
    }

    fun clear() {
        prefs.edit()
            .remove(KEY_DELEGATED_APP)
            .remove(AppMonitorService.KEY_DELEGATED_PKG)
            .remove(AppMonitorService.KEY_DELEGATED_APP_NAME)
            .remove(AppMonitorService.KEY_DELEGATED_DECK_ID)
            .remove(AppMonitorService.KEY_DELEGATED_DECK_IDS)
            .remove(AppMonitorService.KEY_DELEGATED_TARGET)
            .remove(AppMonitorService.KEY_DELEGATED_BASELINE)
            .remove(AppMonitorService.KEY_DELEGATED_CARD_KEYS)
            .remove(AppMonitorService.KEY_DELEGATED_COMPLETE_STREAK)
            .remove(AppMonitorService.KEY_DELEGATED_STARTED_AT)
            .remove(AppMonitorService.KEY_DELEGATED_SEEDED)
            .remove(AppMonitorService.KEY_DELEGATED_LAST_REPS)
            .remove(AppMonitorService.KEY_DELEGATED_TRACKERS)
            .apply()
    }

    private fun owns(source: Installation?, key: String): Boolean =
        source != null && prefs.getString(key, null) == source.key

    private companion object {
        const val KEY_SCOPE_APP = "scope_app"
        const val KEY_DELEGATED_APP = "delegated_flashcard_app"
    }
}
