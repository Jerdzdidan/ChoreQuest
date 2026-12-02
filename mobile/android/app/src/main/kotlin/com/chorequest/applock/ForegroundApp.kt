package com.chorequest.applock

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.os.Build
import android.os.Process

/**
 * Which app is in front, from Android's usage events (AL-3). Needs Usage
 * access, which a grown-up turns on for ChoreQuest in the phone's settings.
 *
 * Each look reads the events since the last one (with a few seconds' overlap,
 * as events can arrive late) and keeps the newest app to come to the front.
 * With no new events, the app in front has not changed.
 *
 * An app that was paused, with nothing else coming to the front for
 * [GONE_AFTER_MS], is gone: [NOTHING] is in front. Some phones show their
 * recent-apps screen, or the home screen, without telling usage stats that
 * anything came to the front, and an app left that way must still lock
 * again. The wait lets an ordinary switch, where the next app resumes a
 * moment after the last one pauses, pass without a flicker.
 */
class ForegroundApp(private val context: Context) {
    private val usage = context.getSystemService(UsageStatsManager::class.java)
    private var lastLook = System.currentTimeMillis() - LOOK_BACK_MS
    private var inFront: String? = null

    /** When the app in front was paused with nothing resumed since, or 0. */
    private var pausedAt = 0L

    fun current(): String? {
        val now = System.currentTimeMillis()
        val from = maxOf(lastLook - OVERLAP_MS, now - LOOK_BACK_MS)
        lastLook = now
        val events = usage?.queryEvents(from, now)
        if (events != null) {
            val event = UsageEvents.Event()
            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                when (event.eventType) {
                    RESUMED -> {
                        inFront = event.packageName
                        pausedAt = 0L
                    }
                    PAUSED -> if (event.packageName == inFront) pausedAt = event.timeStamp
                }
            }
        }
        val front = inFront ?: return null
        return if (pausedAt != 0L && now - pausedAt >= GONE_AFTER_MS) NOTHING else front
    }

    /** Forget the app in front, such as when the screen turns off. */
    fun forget() {
        inFront = null
        pausedAt = 0L
    }

    companion object {
        /** What [current] answers when no app is in front. No package has this name. */
        const val NOTHING = ""

        // ACTIVITY_RESUMED from Android 10, MOVE_TO_FOREGROUND before: the
        // same number. ACTIVITY_PAUSED and MOVE_TO_BACKGROUND likewise.
        private const val RESUMED = 1
        private const val PAUSED = 2
        private const val GONE_AFTER_MS = 1_000L
        private const val OVERLAP_MS = 5_000L
        private const val LOOK_BACK_MS = 60 * 60_000L

        fun hasUsageAccess(context: Context): Boolean {
            val ops = context.getSystemService(AppOpsManager::class.java) ?: return false
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
            } else {
                @Suppress("DEPRECATION")
                ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
            }
            return if (mode == AppOpsManager.MODE_DEFAULT) {
                context.checkSelfPermission(android.Manifest.permission.PACKAGE_USAGE_STATS) ==
                    android.content.pm.PackageManager.PERMISSION_GRANTED
            } else {
                mode == AppOpsManager.MODE_ALLOWED
            }
        }
    }
}
