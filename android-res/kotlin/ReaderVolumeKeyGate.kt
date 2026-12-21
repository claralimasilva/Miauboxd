package com.clara.miauboxd

// Pure dispatch state machine; only MainActivity maps Android KeyEvent fields.
internal class ReaderVolumeKeyGate {
    private var activeLease: Long? = null
    private val pressed = mutableSetOf<Pair<Int, Int>>()

    data class Turn(val lease: Long, val delta: Int)
    data class Decision(val consumed: Boolean = false, val turn: Turn? = null)

    fun arm(lease: Long) {
        if (lease <= 0 || activeLease == lease) return
        activeLease = lease
        pressed.clear()
    }

    fun disarm(lease: Long? = null) {
        if (lease == null || activeLease == lease) {
            activeLease = null
            pressed.clear()
        }
    }

    fun resetPresses() = pressed.clear()

    fun key(
        delta: Int,
        device: Int,
        down: Boolean,
        repeat: Boolean,
        canceled: Boolean,
        available: Boolean,
    ): Decision {
        val lease = activeLease
        if (!available || lease == null || (delta != -1 && delta != 1)) return Decision()
        val key = device to delta
        if (canceled || !down) return Decision(consumed = pressed.remove(key))
        if (repeat) return Decision(consumed = key in pressed)
        if (!pressed.add(key)) return Decision(consumed = true)
        return Decision(consumed = true, turn = Turn(lease, delta))
    }
}
