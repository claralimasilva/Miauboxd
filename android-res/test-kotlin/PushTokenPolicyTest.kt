package com.clara.miauboxd

private const val NOW = 1_000_000L

private fun may(
    owner: String = "a",
    session: String? = "a",
    registered: String? = "a",
    library: String? = "a",
    resetPending: Boolean = false,
    master: Boolean = true,
    choice: Boolean? = true,
    expiry: Long? = NOW + 600_000,
) = PushTokenPolicy.mayRegister(owner, session, registered, library, resetPending, master, choice, expiry, NOW)

fun main() {
    check(may())
    check(may(library = null, choice = null)) { "antes da primeira escolha ou backup" }
    // Another or no account.
    check(!may(session = null))
    check(!may(session = "b"))
    check(!may(registered = null))
    check(!may(registered = "b"))
    check(!may(library = "b"))
    check(!may(owner = "", session = "", registered = "", library = ""))
    // Signing out, or push turned off.
    check(!may(resetPending = true))
    check(!may(master = false))
    check(!may(choice = false))
    // An expired access token is never renewed here.
    check(!may(expiry = null))
    check(!may(expiry = 0))
    check(!may(expiry = NOW - 1))
    check(!may(expiry = NOW + 60_000))
    check(may(expiry = NOW + 60_001))

    for (status in listOf(200, 201, 204)) check(PushTokenPolicy.after(status) == PushTokenPolicy.Result.DONE)
    for (status in listOf(null, 408, 429, 500, 503)) check(PushTokenPolicy.after(status) == PushTokenPolicy.Result.RETRY)
    for (status in listOf(302, 400, 401, 403, 404, 409)) check(PushTokenPolicy.after(status) == PushTokenPolicy.Result.LEAVE_FOR_APP)
    println("PushTokenPolicy: ok")
}
