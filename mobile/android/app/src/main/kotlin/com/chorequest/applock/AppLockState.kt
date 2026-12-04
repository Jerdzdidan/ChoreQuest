package com.chorequest.applock

/**
 * What App Lock holds in memory only (AL-3, rule 9): which locked app is
 * open now, for whom, and until when. Shared by the watcher, the lock screen
 * and the Flutter channel; every change goes through this object's lock.
 *
 * Nothing here is saved. If Android stops ChoreQuest, every open locked app
 * locks again, which is the safe way to fail.
 */
object AppLockState {
    /** The lock screen was asked for, over [pkg]. */
    data class LockRequest(val pkg: String, val reason: String, val at: Long)

    /**
     * Child [childId] spending earned minutes on [pkg]. The server has paid
     * until [paidUntil]; [balanceAfter] is what the child has left beyond it.
     * [more] turns false once the server says there are no more minutes, or
     * cannot be reached, and then [endReason] says which.
     *
     * [seen] turns true once [pkg] is in front: until then ChoreQuest's own
     * lock screen is, and that is not the child leaving. [paused] turns true
     * when the child leaves; what was left of the paid minute is then in
     * [banked]. [startedAt] is when the lock screen handed the app over.
     *
     * [fromReserve] turns true once the minutes come from the child's
     * [OfflineReserve] rather than the server: the phone was offline, or the
     * server said their balance was spent. [balanceAfter] then counts what
     * is left of the reserve, and [token] is empty for a session the lock
     * screen opened offline.
     */
    class ChildSession(
        val childId: Int,
        val pkg: String,
        val token: String,
        var paidUntil: Long,
        var balanceAfter: Int,
        val startedAt: Long,
    ) {
        var more = balanceAfter > 0
        var requesting = false
        var endReason = REASON_TIME_UP
        var warned = false
        var seen = false
        var paused = false
        var fromReserve = false
    }

    /**
     * A grown-up opened [pkg] with their PIN or password. It stays open
     * while it is in front, and locks again as soon as another app, or the
     * home screen, comes to the front.
     */
    class GrownUpPass(val pkg: String, val grantedAt: Long) {
        var lastInFront = 0L
    }

    const val REASON_LOCKED = "locked"
    const val REASON_TIME_UP = "time_up"
    const val REASON_OFFLINE = "offline"

    /** Read by the lock screen when ChoreQuest opens over a locked app. */
    var pending: LockRequest? = null
    var child: ChildSession? = null
    var grownUp: GrownUpPass? = null

    /**
     * Child id to the milliseconds left of a minute the server already
     * spent, kept when the child left the app or the screen turned off. The
     * child's next unlock uses it before any new minute is bought, so a
     * paid minute is never lost and never spent twice.
     */
    val banked = HashMap<Int, Long>()

    /** Why each app last locked, for a moment, so the lock screen can say "Time's up". */
    val endedBecause = HashMap<String, Pair<String, Long>>()

    /**
     * The child leaves: the countdown stops, the rest of the paid minute is
     * banked for them, and the session ends. A minute still being bought is
     * banked when its answer comes. Holds this object's lock.
     */
    fun pause(session: ChildSession, now: Long) {
        if (session.paused) return
        session.paused = true
        val left = session.paidUntil - now
        if (left > 0) banked[session.childId] = (banked[session.childId] ?: 0L) + left
        if (child === session) child = null
    }
}
