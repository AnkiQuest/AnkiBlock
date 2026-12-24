// SPDX-License-Identifier: AGPL-3.0-or-later

package org.ankiquest.ankiblock

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class FlashcardAppChannelTest {

    private fun label(app: FlashcardApp) = "label-${app.name}"

    @Test
    fun `none and unverified carry no candidates`() {
        val none = FlashcardAppState.NoneInstalled.toWire(::label)
        val unverified = FlashcardAppState.Unverified.toWire(::label)

        assertEquals(FlashcardAppWire.STATE_NONE, none["state"])
        assertEquals(FlashcardAppWire.STATE_UNVERIFIED, unverified["state"])
        assertEquals(emptyList<Any>(), none["candidates"])
        assertEquals(emptyList<Any>(), unverified["candidates"])
    }

    @Test
    fun `needs choice lists every candidate`() {
        val wire = FlashcardAppState.NeedsChoice(FlashcardApp.entries).toWire(::label)

        assertEquals(FlashcardAppWire.STATE_NEEDS_CHOICE, wire["state"])
        assertEquals(null, wire["app"])
        assertEquals(
            listOf(
                mapOf("key" to "ANKIDROID", "label" to "label-ANKIDROID"),
                mapOf("key" to "ANKIQUEST", "label" to "label-ANKIQUEST"),
            ),
            wire["candidates"],
        )
    }

    @Test
    fun `ready names the chosen app and the alternatives`() {
        val wire = FlashcardAppState.Ready(FlashcardApp.ANKIQUEST, FlashcardApp.entries).toWire(::label)

        assertEquals(FlashcardAppWire.STATE_READY, wire["state"])
        assertEquals(mapOf("key" to "ANKIQUEST", "label" to "label-ANKIQUEST"), wire["app"])
        assertEquals(2, (wire["candidates"] as List<*>).size)
    }

    @Test
    fun `ready names the installation in use`() {
        val ready = FlashcardAppState.Ready(FlashcardApp.ANKIQUEST, FlashcardApp.entries)
        val before = ready.toWire(::label, Installation(FlashcardApp.ANKIQUEST, 1))
        val after = ready.toWire(::label, Installation(FlashcardApp.ANKIQUEST, 5))

        assertEquals("ANKIQUEST@1", before["installation"])
        assertEquals("ANKIQUEST@5", after["installation"])
        // Switched between the two reads.
        assertEquals(null, ready.toWire(::label, Installation(FlashcardApp.ANKIDROID, 1))["installation"])
    }

    @Test
    fun `a read across a reinstall fails`() {
        val old = Installation(FlashcardApp.ANKIQUEST, 1)
        var current: Installation? = old

        assertEquals("ANKIQUEST@1", readFromOneInstallation({ current }) { it.key })
        assertThrows(InstallationChangedException::class.java) {
            readFromOneInstallation({ current }) { current = old.copy(firstInstalledMs = 5) }
        }
        current = null
        assertEquals(null, readFromOneInstallation({ current }) { it.key })
    }
}
