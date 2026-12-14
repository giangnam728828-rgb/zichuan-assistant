package io.github.ccch1mneyyy.dsh_app.pet

import java.math.BigInteger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** R2: blank tokens and non-integral/out-of-type generations are rejected; valid identity is kept as given. */
class ClipIdentityBoundaryTest {
    private fun event(generation: Any?, token: String? = "t-1", reason: String = "natural") =
        linkedMapOf<String, Any?>(
            "clipToken" to token,
            "runGeneration" to generation,
            "reason" to reason,
        )

    @Test fun tokenRejectsNullEmptyAndBlank() {
        for (token in listOf(null, "", " ", "\t", "\n", "\r\n", "\u00A0")) {
            assertNull("token=$token", ActiveClip.of(token, 1))
            assertEquals("clip_token", ClipEventForwarder.validate(event(1, token = token)))
        }
    }

    @Test fun tokenKeepsOriginalValue() {
        val clip = ActiveClip.of(" a ", 1)!!
        assertEquals(" a ", clip.clipToken)
        assertNull(ClipEventForwarder.validate(event(1, token = " a ")))
    }

    @Test fun generationRejectsNonPositive() {
        for (value in listOf(0, 0L, -1, -5L, Long.MIN_VALUE)) {
            assertNull(ActiveClip.of("a", (value as Number).toLong()))
            assertEquals("run_generation", ClipEventForwarder.validate(event(value)))
        }
    }

    @Test fun generationAcceptsIntegralTypesOnly() {
        for (value in listOf(42, 42L, 42.toShort(), 42.toByte(), Long.MAX_VALUE)) {
            assertNull("value=$value", ClipEventForwarder.validate(event(value)))
        }
    }

    @Test fun generationRejectsFractionalNonFiniteStringBooleanAndBigInteger() {
        val invalid = listOf<Any?>(
            3.5,
            20.9,
            7.0,
            Double.NaN,
            Double.POSITIVE_INFINITY,
            Double.NEGATIVE_INFINITY,
            3.5f,
            "7",
            true,
            BigInteger("7"),
            null,
        )
        for (value in invalid) {
            assertEquals("value=$value", "run_generation", ClipEventForwarder.validate(event(value)))
        }
    }

    @Test fun payloadShapeRejectsExtraKeys() {
        val e = event(1)
        e["extra"] = "x"
        assertEquals("shape", ClipEventForwarder.validate(e))
    }

    @Test fun reasonStillOnlyNaturalOrCancelled() {
        assertNull(ClipEventForwarder.validate(event(1, reason = "natural")))
        assertNull(ClipEventForwarder.validate(event(1, reason = "cancelled")))
        assertEquals("reason", ClipEventForwarder.validate(event(1, reason = "timeout")))
        assertEquals("reason", ClipEventForwarder.validate(event(1, reason = "done")))
    }
}
