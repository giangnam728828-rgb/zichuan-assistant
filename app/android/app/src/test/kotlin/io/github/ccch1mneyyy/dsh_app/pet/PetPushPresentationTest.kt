package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class PetPushPresentationTest {
    private fun payload(schema: Int = 1, display: String = "working"): Map<String, Any?> = mapOf(
        "state" to "working",
        "tier" to 2,
        "active" to true,
        "packId" to "user-zichuan",
        "size" to "medium",
        "presentation" to mapOf(
            "schemaVersion" to schema,
            "displayState" to display,
            "layout" to "typing",
            "overlayClip" to "typingScene",
            "presentationRevision" to 42,
            "runGeneration" to 123456789,
            "clipToken" to "dart-7f3a-42-typingScene-1",
            "legacyState" to "working",
            "legacyTier" to 2,
        ),
    )

    @Test
    fun readsThePresentationBlock() {
        val p = PetPush.fromMap(payload(), 1_000)
        assertEquals("typing", p.layout)
        assertEquals("typingScene", p.overlayClip)
        assertEquals("working", p.displayState)
        assertEquals(42L, p.revision)
        assertEquals(123456789L, p.runGeneration)
        assertEquals("dart-7f3a-42-typingScene-1", p.clipToken)
        // Legacy fields keep their meaning.
        assertEquals("working", p.state)
        assertEquals(2, p.tier)
    }

    @Test
    fun anUnknownSchemaIsIgnoredAsAWhole() {
        val p = PetPush.fromMap(payload(schema = 2), 1_000)
        assertNull(p.displayState)
        assertNull(p.layout)
        assertNull(p.revision)
        assertEquals("working", p.state)
    }

    @Test
    fun anUnknownDisplayStateIsNullNotIdle() {
        val p = PetPush.fromMap(payload(display = "success2"), 1_000)
        assertNull(p.displayState)
        assertEquals("working", p.state)
    }

    @Test
    fun anOldSenderWithoutPresentationStillWorks() {
        val p = PetPush.fromMap(mapOf("state" to "working", "active" to true, "size" to "medium"), 1_000)
        assertNull(p.displayState)
        assertNull(p.revision)
        assertEquals("working", p.state)
        assertNotNull(p.size)
    }
}
