// SPDX-License-Identifier: AGPL-3.0-or-later

package org.ankiquest.ankiblock

import android.content.SharedPreferences

/**
 * Finds the reviews made outside a session. The card keys and their baselines
 * belong to one installed flashcard app and one set of decks: the same key can be
 * another card elsewhere, so a change of either starts over from the current state.
 * Reviews already counted stay counted, because the totals are kept elsewhere.
 */
class PassiveStudyTracker(private val prefs: SharedPreferences, private val cards: CardSource) {

    private val trackers = mutableMapOf<String, KeyTracker>()

    /** Reviews in [deckIds] of [source] since the last call. */
    fun newReviews(source: Installation, deckIds: List<Long>): Int {
        val owner = "${source.key}:${deckIds.sorted().joinToString(",")}"
        if (prefs.getString(KEY_OWNER, null) != owner) {
            reset()
            prefs.edit().putString(KEY_OWNER, owner).apply()
        }

        val keys = cards.trackDecks(prefs, AppMonitorService.KEY_PASSIVE_CARD_KEYS, deckIds, trackers)
        val reviews = cards.countValidReviews(keys, trackers)
        // The app was switched, replaced or became unavailable while its cards were read.
        if (cards.installation() != source) {
            reset()
            return 0
        }
        trackers.values.forEach { it.credited = 0 }
        return reviews
    }

    /** Forgets the cards, so the next call takes new baselines. */
    fun reset() {
        trackers.clear()
        prefs.edit().remove(KEY_OWNER).remove(AppMonitorService.KEY_PASSIVE_CARD_KEYS).apply()
    }

    private companion object {
        const val KEY_OWNER = "passive_card_owner"
    }
}
