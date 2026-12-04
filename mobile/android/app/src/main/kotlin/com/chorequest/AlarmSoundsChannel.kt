package com.chorequest

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

/**
 * Where quest alarms get their sound (PS-8): this phone's own alarm sounds,
 * and music added from its files. Nothing leaves the phone. What the alarm
 * plugin rings is a copy in the app's own files, made here, so it still
 * rings with the app closed; a phone without the chosen sound rings its own
 * alarm sound.
 *
 * - list: the phone's alarm sounds, by title.
 * - defaultTitle: the title of the alarm sound the phone is set to.
 * - copy: one sound or music file into the app's files, for the alarm.
 * - pickMusic: Android's own file picker, for audio.
 * - preview, stopPreview: a few seconds of a sound, on the alarm volume,
 *   getting louder as it starts, as the alarm does.
 */
class AlarmSoundsChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.chorequest/alarm_sounds")
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var picking: MethodChannel.Result? = null
    private var player: MediaPlayer? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "list" -> background(result) { list() }
                "defaultTitle" -> background(result) { defaultTitle() }
                "copy" -> background(result) {
                    copy(
                        call.argument<String>("uri") ?: throw IOException("No sound"),
                        call.argument<String>("dir") ?: throw IOException("No folder"),
                        call.argument<String>("stem") ?: throw IOException("No name"),
                    )
                }
                "pickMusic" -> pickMusic(result)
                "preview" -> {
                    preview(call.argument<String>("uri"), call.argument<String>("path"))
                    result.success(null)
                }
                "stopPreview" -> {
                    stopPreview()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** From MainActivity: the file picker's answer. True when it was this. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_MUSIC) return false
        val result = picking ?: return true
        picking = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return true
        }
        background(result) {
            val (name, size) = describe(uri)
            mapOf("uri" to uri.toString(), "name" to name, "size" to size)
        }
        return true
    }

    fun dispose() {
        stopPreview()
        io.shutdown()
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error("alarm_sounds", e.message, null) }
            }
        }
    }

    private fun list(): List<Map<String, String>> {
        val manager = RingtoneManager(activity.applicationContext).apply { setType(RingtoneManager.TYPE_ALARM) }
        val sounds = mutableListOf<Map<String, String>>()
        val seen = HashSet<String>()
        val cursor = manager.cursor
        try {
            while (cursor.moveToNext()) {
                val title = cursor.getString(RingtoneManager.TITLE_COLUMN_INDEX) ?: continue
                // A title is the key, so the first of two with one name wins.
                if (!seen.add(title)) continue
                val uri = manager.getRingtoneUri(cursor.position) ?: continue
                sounds.add(mapOf("title" to title, "uri" to uri.toString()))
            }
        } finally {
            cursor.close()
        }
        return sounds
    }

    private fun defaultTitle(): String? {
        val uri = RingtoneManager.getActualDefaultRingtoneUri(activity, RingtoneManager.TYPE_ALARM) ?: return null
        return RingtoneManager.getRingtone(activity, uri)?.getTitle(activity)
    }

    /** Copies [uri] to [dir]/[stem] plus its own extension; the path. */
    private fun copy(uri: String, dir: String, stem: String): String {
        val folder = File(dir).canonicalFile
        val data = activity.filesDir.parentFile!!.canonicalFile
        if (!folder.path.startsWith(data.path + File.separator)) throw IOException("Outside the app's files")
        if (stem.isEmpty() || stem.contains('/') || stem.contains("..")) throw IOException("Bad name")
        folder.mkdirs()
        val source = Uri.parse(uri)
        val target = File(folder, stem + extensionOf(source))
        val part = File(folder, target.name + ".part")
        activity.contentResolver.openInputStream(source).use { input ->
            if (input == null) throw IOException("Cannot read the sound")
            part.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                var total = 0L
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    total += read
                    if (total > MAX_BYTES) throw IOException("too_big")
                    output.write(buffer, 0, read)
                }
            }
        }
        if (target.exists()) target.delete()
        if (!part.renameTo(target)) throw IOException("Cannot save the sound")
        return target.absolutePath
    }

    /** ".mp3" from the file's own name, else from its type, else none. */
    private fun extensionOf(uri: Uri): String {
        val name = describe(uri).first
        val dot = name.lastIndexOf('.')
        if (dot > 0) {
            val ext = name.substring(dot + 1)
            if (ext.length in 1..5 && ext.all { it.isLetterOrDigit() }) return ".${ext.lowercase()}"
        }
        val type = activity.contentResolver.getType(uri) ?: return ""
        val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(type) ?: return ""
        return ".$ext"
    }

    /** The file's display name and size in bytes (-1 when unknown). */
    private fun describe(uri: Uri): Pair<String, Long> {
        try {
            activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val name = cursor.getString(0) ?: ""
                    val size = if (cursor.isNull(1)) -1L else cursor.getLong(1)
                    return name to size
                }
            }
        } catch (_: Exception) {
            // Not a document this phone can describe: no name.
        }
        return "" to -1L
    }

    private fun pickMusic(result: MethodChannel.Result) {
        if (picking != null) {
            result.error("alarm_sounds", "Already choosing", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("audio/*")
        picking = result
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST_MUSIC)
        } catch (_: ActivityNotFoundException) {
            picking = null
            result.error("alarm_sounds", "unavailable", null)
        }
    }

    private fun preview(uri: String?, path: String?) {
        stopPreview()
        val next = MediaPlayer()
        try {
            next.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
            when {
                path != null -> next.setDataSource(path)
                uri != null -> next.setDataSource(activity, Uri.parse(uri))
                else -> next.setDataSource(activity, Settings.System.DEFAULT_ALARM_ALERT_URI)
            }
            next.setVolume(START_VOLUME, START_VOLUME)
            next.setOnPreparedListener {
                if (player !== it) return@setOnPreparedListener
                it.start()
                ramp(it, System.currentTimeMillis())
            }
            next.setOnErrorListener { _, _, _ ->
                stopPreview()
                true
            }
            player = next
            next.prepareAsync()
            main.postDelayed(stopper, PREVIEW_MS)
        } catch (_: Exception) {
            // A sound that will not play is silent; the parent can still choose it.
            if (player === next) player = null
            next.release()
        }
    }

    private fun ramp(playing: MediaPlayer, started: Long) {
        main.postDelayed({
            if (player !== playing) return@postDelayed
            val done = (System.currentTimeMillis() - started).toFloat() / RAMP_MS
            val volume = if (done >= 1f) 1f else START_VOLUME + (1f - START_VOLUME) * done
            try {
                playing.setVolume(volume, volume)
            } catch (_: Exception) {
                return@postDelayed
            }
            if (done < 1f) ramp(playing, started)
        }, 100)
    }

    private val stopper = Runnable { stopPreview() }

    private fun stopPreview() {
        main.removeCallbacks(stopper)
        val playing = player ?: return
        player = null
        try {
            playing.stop()
        } catch (_: Exception) {
            // Not started yet.
        }
        playing.release()
    }

    companion object {
        private const val REQUEST_MUSIC = 4711
        private const val MAX_BYTES = 30L * 1024 * 1024
        private const val PREVIEW_MS = 12_000L
        private const val RAMP_MS = 1_200f
        private const val START_VOLUME = 0.15f
    }
}
