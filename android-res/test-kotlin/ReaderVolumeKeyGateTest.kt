package com.clara.miauboxd

private class ReaderVolumeKeyGateTest {
    private val gate = ReaderVolumeKeyGate()

    private fun key(
        delta: Int = 1,
        down: Boolean = true,
        repeat: Boolean = false,
        canceled: Boolean = false,
        available: Boolean = true,
        device: Int = 3,
    ) = gate.key(delta, device, down, repeat, canceled, available)

    fun inactiveWindowAndOutsideReaderDoNotConsume() {
        assertFalse(key().consumed)
        gate.arm(1)
        assertFalse(key(available = false).consumed)
        assertFalse(key(delta = 0).consumed)
        gate.disarm(1)
        assertFalse(key().consumed)
    }

    fun oneTurnPerPressWithDirectionRepeatAndRelease() {
        gate.arm(4)
        assertEquals(ReaderVolumeKeyGate.Turn(4, 1), key().turn)
        assertTrue(key(repeat = true).consumed)
        assertNull(key(repeat = true).turn)
        assertNull(key().turn)
        assertTrue(key(down = false).consumed)
        assertEquals(ReaderVolumeKeyGate.Turn(4, -1), key(delta = -1).turn)
        assertTrue(key(delta = -1, down = false, canceled = true).consumed)
        assertFalse(key(delta = -1, repeat = true).consumed)
        assertEquals(ReaderVolumeKeyGate.Turn(4, -1), key(delta = -1).turn)
    }

    fun staleTokensPauseAndFocusLossCannotClaimOldPresses() {
        gate.arm(8)
        assertEquals(ReaderVolumeKeyGate.Turn(8, 1), key().turn)
        gate.arm(9)
        gate.disarm(8)
        assertFalse(key(repeat = true).consumed)
        assertEquals(ReaderVolumeKeyGate.Turn(9, 1), key().turn)
        gate.resetPresses()
        assertFalse(key(down = false).consumed)
        assertEquals(ReaderVolumeKeyGate.Turn(9, 1), key().turn)
        gate.disarm()
        assertFalse(key().consumed)
        assertFalse(key(repeat = true).consumed)
    }
}

fun main() {
    ReaderVolumeKeyGateTest().inactiveWindowAndOutsideReaderDoNotConsume()
    ReaderVolumeKeyGateTest().oneTurnPerPressWithDirectionRepeatAndRelease()
    ReaderVolumeKeyGateTest().staleTokensPauseAndFocusLossCannotClaimOldPresses()
    println("All 3 Android volume key gate tests passed")
}

private fun assertFalse(value: Boolean) = check(!value)
private fun assertTrue(value: Boolean) = check(value)
private fun assertNull(value: Any?) = check(value == null)
private fun assertEquals(expected: Any?, actual: Any?) =
    check(expected == actual) { "Expected $expected, actual $actual" }
