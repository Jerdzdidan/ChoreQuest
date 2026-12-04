package com.chorequest.applock

import android.content.Context
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec

/**
 * Each child's offline reserve on this phone (rule 9, as amended): minutes
 * the server already wrote as spent, for a locked app to use while the
 * phone cannot reach the server, or once the child's balance there is gone.
 *
 * Kept per child: the server's reserve id, the minutes left and drawn, the
 * apps opened with it (reported, then recorded as unlocks, rule 10), the
 * child's name and face for the lock screen offline, and a salted verifier
 * of their PIN, saved when they last typed it with the server reachable.
 * Five wrong PINs turn offline unlocking off for that child until they sign
 * in again online.
 *
 * In the app's no-backup folder, like [AppLockConfig]: readable by the
 * watcher with Flutter not running. Every call holds this object's lock.
 */
class OfflineReserve private constructor(private val file: File) {
    private class Entry(
        var reserveId: Long = 0L,
        var left: Int = 0,
        var used: Int = 0,
        var unlocks: MutableList<Pair<String, Long>> = mutableListOf(),
        var name: String = "",
        var avatar: String = "",
        var household: String = "",
        var salt: String = "",
        var verifier: String = "",
        var wrong: Int = 0,
    )

    private val children = HashMap<Int, Entry>()

    /** Minutes [childId] has left here. */
    @Synchronized
    fun left(childId: Int): Int = children[childId]?.left ?: 0

    /**
     * One minute of the reserve, for the watcher or the lock screen. The
     * minutes left afterwards, or null when there were none.
     */
    @Synchronized
    fun draw(childId: Int): Int? {
        val entry = children[childId] ?: return null
        if (entry.left <= 0) return null
        entry.left -= 1
        entry.used += 1
        save()
        return entry.left
    }

    /** A locked app opened from the reserve, to be recorded when the phone is back online. */
    @Synchronized
    fun opened(childId: Int, pkg: String, at: Long) {
        val entry = children[childId] ?: return
        if (entry.unlocks.size < MAX_UNLOCKS) entry.unlocks.add(pkg to at)
        save()
    }

    /** What the next report to the server carries for [childId]. */
    @Synchronized
    fun report(childId: Int): Map<String, Any?> {
        val entry = children[childId]
        return mapOf(
            "reserve_id" to entry?.reserveId?.takeIf { it > 0 },
            "used_minutes" to (entry?.used ?: 0),
            "unlocks" to (entry?.unlocks ?: emptyList()).map { mapOf("package" to it.first, "at" to it.second) },
        )
    }

    /**
     * The server's answer to a report that carried [reportedUsed] minutes
     * and [reportedUnlocks] openings: the old reserve is settled, and
     * [minutes] are the new one ([reserveId] 0 for none). Anything drawn or
     * opened after the report was read is carried into the new reserve.
     * The minutes left afterwards.
     */
    @Synchronized
    fun keep(childId: Int, reserveId: Long, minutes: Int, reportedUsed: Int, reportedUnlocks: Int): Int {
        val entry = children.getOrPut(childId) { Entry() }
        val carried = (entry.used - reportedUsed).coerceIn(0, minutes.coerceAtLeast(0))
        entry.reserveId = reserveId
        entry.used = carried
        entry.left = (minutes - carried).coerceAtLeast(0)
        entry.unlocks = entry.unlocks.drop(reportedUnlocks.coerceAtLeast(0)).toMutableList()
        save()
        return entry.left
    }

    /** [pin] was just accepted by the server: offline, it is checked against this. */
    @Synchronized
    fun rememberPin(childId: Int, pin: String, name: String, avatar: String, household: String) {
        val entry = children.getOrPut(childId) { Entry() }
        val salt = ByteArray(16).also { SecureRandom().nextBytes(it) }
        entry.salt = Base64.encodeToString(salt, Base64.NO_WRAP)
        entry.verifier = Base64.encodeToString(hash(pin, salt), Base64.NO_WRAP)
        entry.wrong = 0
        entry.name = name
        entry.avatar = avatar
        entry.household = household.uppercase()
        save()
    }

    /** "ok", "wrong", "locked" (too many wrong PINs) or "none" (never typed online here). */
    @Synchronized
    fun checkPin(childId: Int, pin: String): String {
        val entry = children[childId] ?: return PIN_NONE
        if (entry.verifier.isEmpty()) return PIN_NONE
        if (entry.wrong >= MAX_WRONG) return PIN_LOCKED
        val salt = Base64.decode(entry.salt, Base64.NO_WRAP)
        val expected = Base64.decode(entry.verifier, Base64.NO_WRAP)
        if (MessageDigest.isEqual(hash(pin, salt), expected)) {
            entry.wrong = 0
            save()
            return PIN_OK
        }
        entry.wrong += 1
        save()
        return if (entry.wrong >= MAX_WRONG) PIN_LOCKED else PIN_WRONG
    }

    /**
     * The children of [household] the lock screen can offer offline: those
     * whose PIN this phone knows. A child of another household that once
     * used this phone is never offered.
     */
    @Synchronized
    fun offlineChildren(household: String): List<Map<String, Any>> = children.entries
        .filter { it.value.verifier.isNotEmpty() && it.value.household == household.uppercase() }
        .sortedBy { it.value.name.lowercase() }
        .map { (id, entry) -> mapOf("id" to id, "name" to entry.name, "avatar" to entry.avatar, "left" to entry.left) }

    private fun hash(pin: String, salt: ByteArray): ByteArray {
        val spec = PBEKeySpec(pin.toCharArray(), salt, ITERATIONS, 256)
        return try {
            SecretKeyFactory.getInstance("PBKDF2WithHmacSHA1").generateSecret(spec).encoded
        } finally {
            spec.clearPassword()
        }
    }

    @Synchronized
    private fun load() {
        try {
            if (!file.exists()) return
            val json = JSONObject(file.readText())
            for (key in json.keys()) {
                val raw = json.getJSONObject(key)
                val unlocks = raw.optJSONArray("unlocks") ?: JSONArray()
                children[key.toInt()] = Entry(
                    reserveId = raw.optLong("reserve_id", 0L),
                    left = raw.optInt("left", 0),
                    used = raw.optInt("used", 0),
                    unlocks = (0 until unlocks.length()).map {
                        val unlock = unlocks.getJSONObject(it)
                        unlock.getString("package") to unlock.getLong("at")
                    }.toMutableList(),
                    name = raw.optString("name"),
                    avatar = raw.optString("avatar"),
                    household = raw.optString("household"),
                    salt = raw.optString("salt"),
                    verifier = raw.optString("verifier"),
                    wrong = raw.optInt("wrong", 0),
                )
            }
        } catch (_: Exception) {
            // Unreadable: no reserve here. The server keeps what it set
            // aside as spent until a report settles it.
            children.clear()
        }
    }

    private fun save() {
        val json = JSONObject()
        for ((id, entry) in children) {
            json.put(
                id.toString(),
                JSONObject()
                    .put("reserve_id", entry.reserveId)
                    .put("left", entry.left)
                    .put("used", entry.used)
                    .put("unlocks", JSONArray(entry.unlocks.map { JSONObject().put("package", it.first).put("at", it.second) }))
                    .put("name", entry.name)
                    .put("avatar", entry.avatar)
                    .put("household", entry.household)
                    .put("salt", entry.salt)
                    .put("verifier", entry.verifier)
                    .put("wrong", entry.wrong),
            )
        }
        file.parentFile?.mkdirs()
        val temp = File(file.path + ".tmp")
        temp.writeText(json.toString())
        if (!temp.renameTo(file)) {
            file.writeText(json.toString())
            temp.delete()
        }
    }

    companion object {
        const val PIN_OK = "ok"
        const val PIN_WRONG = "wrong"
        const val PIN_LOCKED = "locked"
        const val PIN_NONE = "none"

        private const val MAX_WRONG = 5
        private const val MAX_UNLOCKS = 200
        private const val ITERATIONS = 20_000

        @Volatile
        private var instance: OfflineReserve? = null

        fun of(context: Context): OfflineReserve =
            instance ?: synchronized(this) {
                instance ?: OfflineReserve(File(context.applicationContext.noBackupFilesDir, "offline_reserve.json"))
                    .also { it.load(); instance = it }
            }
    }
}
