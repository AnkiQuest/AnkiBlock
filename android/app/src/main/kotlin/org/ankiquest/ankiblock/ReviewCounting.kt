// SPDX-License-Identifier: AGPL-3.0-or-later

package org.ankiquest.ankiblock

import android.content.SharedPreferences

/** Anki card type codes from the collection. */
const val CARD_TYPE_NEW = 0
const val CARD_TYPE_LEARNING = 1
const val CARD_TYPE_REVIEW = 2
const val CARD_TYPE_RELEARNING = 3

/**
 * Learning/relearning Again reschedules due within a few minutes.
 * Hard/Good/Easy push the due horizon further out.
 */
private const val AGAIN_LEARNING_MAX_DUE_SECONDS = 180L

data class CardSnapshot(
    val reps: Int,
    val lapses: Int,
    val type: Int,
    val queue: Int,
    val due: Long,
    val interval: Int = 0,
)

/**
 * Tracks per-card reps/lapses while the user studies in AnkiDroid so we can
 * ignore "Again" presses (lapse++) and learning-cycle Agains that re-enter
 * the schedule shortly after leaving it.
 */
data class KeyTracker(
    var lastReps: Int,
    var lastLapses: Int,
    var lastDue: Long = 0L,
    var lastType: Int = CARD_TYPE_NEW,
    var credited: Int = 0,
) {
    constructor(card: CardSnapshot) : this(card.reps, card.lapses, card.due, card.type)

    fun moveTo(card: CardSnapshot) {
        lastReps = card.reps
        lastLapses = card.lapses
        lastDue = card.due
        lastType = card.type
    }
}

/** Reads cards of the flashcard app in use. */
interface CardSource {
    /** Null while no flashcard app is usable. */
    fun installation(): Installation?

    fun scheduleCardKeys(deckId: Long, limit: Int): List<String>

    /** Null if the card is not there or cannot be read. */
    fun queryCard(noteId: Long, cardOrd: Int): CardSnapshot?
}

private fun CardSource.queryCard(key: String): CardSnapshot? {
    val parts = key.split(":")
    if (parts.size != 2) {
        return null
    }
    val noteId = parts[0].toLongOrNull() ?: return null
    val cardOrd = parts[1].toIntOrNull() ?: return null
    return queryCard(noteId, cardOrd)
}

/**
 * Adds the cards now due in [deckIds] to those saved under [keysPrefKey], with
 * a baseline in [trackers] for each new one. Returns all saved card keys.
 */
fun CardSource.trackDecks(
    prefs: SharedPreferences,
    keysPrefKey: String,
    deckIds: List<Long>,
    trackers: MutableMap<String, KeyTracker>,
): List<String> {
    val saved = prefs.getString(keysPrefKey, null).orEmpty().split(",").filter { it.isNotBlank() }
    if (saved.isEmpty()) {
        trackers.clear()
    }
    if (trackers.isEmpty()) {
        seedTrackers(saved, trackers)
    }
    val due = deckIds.flatMap { scheduleCardKeys(it, AppMonitorService.PASSIVE_SNAPSHOT_LIMIT) }
    val added = due.toSet() - saved.toSet()
    if (added.isEmpty()) {
        return saved
    }

    seedTrackers(added, trackers)
    val keys = saved + added
    prefs.edit().putString(keysPrefKey, keys.joinToString(",")).apply()
    return keys
}

private fun CardSource.seedTrackers(keys: Collection<String>, into: MutableMap<String, KeyTracker>) {
    for (key in keys) {
        if (key !in into) {
            queryCard(key)?.let { into[key] = KeyTracker(it) }
        }
    }
}

/**
 * Counts cards studied toward the daily / session target.
 *
 * Hard, Good, and Easy count; Again does not (review lapse++, or learning
 * cards rescheduled within [AGAIN_LEARNING_MAX_DUE_SECONDS]). The first
 * successful read of a card is its baseline, never a review.
 */
fun CardSource.countValidReviews(keys: List<String>, trackers: MutableMap<String, KeyTracker>): Int {
    for (key in keys) {
        val card = queryCard(key) ?: continue
        val tracker = trackers.getOrPut(key) { KeyTracker(card) }
        // More than one at once is a stale baseline, e.g. the first poll after upgrading the query path.
        if (card.reps - tracker.lastReps == 1 && shouldCreditStudy(card, tracker, card.lapses - tracker.lastLapses)) {
            tracker.credited += 1
        }
        if (card.reps > tracker.lastReps) {
            tracker.moveTo(card)
        }
    }
    return trackers.values.sumOf { it.credited }
}

/**
 * True when the answer should count as studied: Hard, Good, or Easy — not Again.
 *
 * Review Again increments lapses. Learning/relearning Again reschedules due
 * within a few minutes without bumping lapses.
 */
private fun shouldCreditStudy(
    card: CardSnapshot,
    tracker: KeyTracker,
    lapseInc: Int,
): Boolean {
    if (lapseInc > 0) return false

    when (card.type) {
        CARD_TYPE_REVIEW -> return true
        CARD_TYPE_LEARNING, CARD_TYPE_RELEARNING -> {
            val nowSec = System.currentTimeMillis() / 1000
            val secondsUntilDue = card.due - nowSec
            if (secondsUntilDue in 0 until AGAIN_LEARNING_MAX_DUE_SECONDS) {
                return false
            }
            if (card.due >= tracker.lastDue + AGAIN_LEARNING_MAX_DUE_SECONDS) {
                return true
            }
            return secondsUntilDue >= AGAIN_LEARNING_MAX_DUE_SECONDS
        }
        else -> return true
    }
}
