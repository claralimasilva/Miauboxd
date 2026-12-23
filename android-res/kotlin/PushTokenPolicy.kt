package com.clara.miauboxd

/** Rules for registering a rotated FCM token while the app is closed. Without
 * Android types, so they are tested on a plain JVM. */
internal object PushTokenPolicy {
    enum class Result { DONE, RETRY, LEAVE_FOR_APP }

    /** Longer than one attempt, so the access token does not expire halfway. */
    private const val MARGIN_MS = 60_000L

    /** Nothing is sent unless the bound account is still the signed-in one,
     * push is on, and the access token is valid. The refresh token works only
     * once and belongs to the app: using it here could sign the person out. */
    fun mayRegister(
        owner: String,
        sessionUser: String?,
        registeredOwner: String?,
        libraryOwner: String?,
        resetPending: Boolean,
        masterEnabled: Boolean,
        choice: Boolean?,
        accessExpiry: Long?,
        now: Long,
    ): Boolean = owner.isNotEmpty() &&
        sessionUser == owner &&
        registeredOwner == owner &&
        (libraryOwner == null || libraryOwner == owner) &&
        !resetPending && masterEnabled && choice != false &&
        accessExpiry != null && accessExpiry > now + MARGIN_MS

    /** [status] is null when the server was not reached. */
    fun after(status: Int?): Result = when (status) {
        null, 408, 429 -> Result.RETRY
        in 200..299 -> Result.DONE
        in 500..599 -> Result.RETRY
        else -> Result.LEAVE_FOR_APP
    }
}
