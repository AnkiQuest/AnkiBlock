// SPDX-License-Identifier: AGPL-3.0-or-later

package org.ankiquest.ankiblock

import android.content.SharedPreferences

/**
 * The study scope and the delegated session in SharedPreferences, each with
 * the flashcard app it belongs to. Deck and card IDs mean nothing in another
 * app, so nothing is read back for an app other than the owner. Data saved
 * without an owner belongs to no app.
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

    fun saveScope(app: FlashcardApp?, deckIds: List<Long>) {
        prefs.edit()
            .putString(KEY_SCOPE_APP, app?.name)
            .putString(AppMonitorService.KEY_SCOPE_DECK_IDS, deckIds.joinToString(","))
            .apply()
    }

    /** Decks in scope for [app]; empty if the saved scope is another app's. */
    fun scopeDeckIds(app: FlashcardApp?): List<Long> {
        if (!owns(app, KEY_SCOPE_APP)) {
            return emptyList()
        }
        return AppMonitorService.parseScopeDeckIds(
            prefs.getString(AppMonitorService.KEY_SCOPE_DECK_IDS, null),
        )
    }

    /** The session in progress, if it belongs to [app]. */
    fun session(app: FlashcardApp?): Session? {
        val pkg = prefs.getString(AppMonitorService.KEY_DELEGATED_PKG, null)
        if (pkg.isNullOrBlank() || !owns(app, KEY_DELEGATED_APP)) {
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

    /** The session to continue instead of starting [wanted]: same app, destination, target and decks. */
    fun resumable(app: FlashcardApp, wanted: Session): Session? {
        val existing = session(app) ?: return null
        val same = existing.packageName == wanted.packageName &&
            existing.target == wanted.target &&
            existing.deckIds.toSet() == wanted.deckIds.toSet()
        if (!same || existing.completed == 0 || existing.completed >= existing.target) {
            return null
        }
        return existing
    }

    /** Replaces the session. If it cannot be saved, no session is left and this returns false. */
    fun start(app: FlashcardApp, session: Session, nowMs: Long): Boolean {
        val saved = prefs.edit()
            .putString(KEY_DELEGATED_APP, app.name)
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

    private fun owns(app: FlashcardApp?, key: String): Boolean =
        app != null && prefs.getString(key, null) == app.name

    private companion object {
        const val KEY_SCOPE_APP = "scope_app"
        const val KEY_DELEGATED_APP = "delegated_flashcard_app"
    }
}
