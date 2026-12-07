// SPDX-License-Identifier: AGPL-3.0-or-later

package org.ankiquest.ankiblock

/** Values of the `state` key the Dart side reads; keep in step with `flashcard_app.dart`. */
object FlashcardAppWire {
    const val STATE_NONE = "none"
    const val STATE_UNVERIFIED = "unverified"
    const val STATE_NEEDS_CHOICE = "needsChoice"
    const val STATE_READY = "ready"
}

/** Method channel form of [FlashcardAppState]: plain maps and lists only. */
fun FlashcardAppState.toWire(label: (FlashcardApp) -> String): Map<String, Any?> {
    fun entry(app: FlashcardApp) = mapOf("key" to app.name, "label" to label(app))

    return when (this) {
        FlashcardAppState.NoneInstalled -> mapOf(
            "state" to FlashcardAppWire.STATE_NONE,
            "app" to null,
            "candidates" to emptyList<Map<String, String>>(),
        )
        FlashcardAppState.Unverified -> mapOf(
            "state" to FlashcardAppWire.STATE_UNVERIFIED,
            "app" to null,
            "candidates" to emptyList<Map<String, String>>(),
        )
        is FlashcardAppState.NeedsChoice -> mapOf(
            "state" to FlashcardAppWire.STATE_NEEDS_CHOICE,
            "app" to null,
            "candidates" to candidates.map(::entry),
        )
        is FlashcardAppState.Ready -> mapOf(
            "state" to FlashcardAppWire.STATE_READY,
            "app" to entry(app),
            "candidates" to candidates.map(::entry),
        )
    }
}
