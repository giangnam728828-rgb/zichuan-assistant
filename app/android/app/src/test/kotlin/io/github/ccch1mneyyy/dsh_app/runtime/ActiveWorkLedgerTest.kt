package io.github.ccch1mneyyy.dsh_app.runtime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 保活租约的计数规则（V5.0.5 · P0 · 5）：议会和团队各挂各的，最后一个走的人
 * 才让前台服务退场；重复挂/摘不能把服务钉死或提前放掉。
 *
 * [ActiveWorkLedger.set] 的返回值：true = 现在还有人挂着（挂上新的，或摘掉后仍有别人），
 * false = 摘掉最后一份、可以退前台，null = 这次调用什么都没变。
 */
class ActiveWorkLedgerTest {

    @Test
    fun `first lease asks for the hold and the last one releases it`() {
        val ledger = ActiveWorkLedger()
        assertEquals(true, ledger.set("council:r1", true))
        assertFalse(ledger.isEmpty())
        assertEquals(listOf("council:r1"), ledger.names())
        assertEquals(false, ledger.set("council:r1", false))
        assertTrue(ledger.isEmpty())
    }

    @Test
    fun `a second worker keeps the hold after the first leaves`() {
        val ledger = ActiveWorkLedger()
        assertEquals(true, ledger.set("council:r1", true))
        assertEquals(true, ledger.set("team:t1", true))
        // 议会走了但团队还在：前台不能退。
        assertEquals(true, ledger.set("council:r1", false))
        assertFalse(ledger.isEmpty())
        assertEquals(listOf("team:t1"), ledger.names())
        assertEquals(false, ledger.set("team:t1", false))
        assertTrue(ledger.isEmpty())
    }

    @Test
    fun `repeats change nothing, so a resumed run does not start the service twice`() {
        val ledger = ActiveWorkLedger()
        assertEquals(true, ledger.set("council:r1", true))
        assertNull(ledger.set("council:r1", true))
        // 摘一个没挂过的名字也不该改变结论。
        assertNull(ledger.set("council:r9", false))
        assertFalse(ledger.isEmpty())
    }

    @Test
    fun `release all clears every name at once`() {
        val ledger = ActiveWorkLedger()
        ledger.set("council:r1", true)
        ledger.set("team:t1", true)
        ledger.clear()
        assertTrue(ledger.isEmpty())
        assertEquals(emptyList<String>(), ledger.names())
    }
}
