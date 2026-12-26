package com.chorequest

import android.content.Context
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Signals a child can hear and feel during a quest. With the phone strapped on
 * the head or the chest its screen is out of sight, so the ring that fills and
 * the Done button say nothing to the child doing the chore.
 *
 * - seen: one short buzz and beep. The phone recognises the chore.
 * - done: two longer ones. Done is on the screen.
 *
 * The beep plays at the media volume; a silent phone still buzzes.
 */
class CueChannel(private val context: Context, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())

    init {
        MethodChannel(messenger, "com.chorequest/cues").setMethodCallHandler { call, result ->
            when (call.method) {
                "seen" -> {
                    buzz(longArrayOf(0, 150))
                    beep(ToneGenerator.TONE_PROP_BEEP, 150)
                    result.success(null)
                }
                "done" -> {
                    buzz(longArrayOf(0, 350, 200, 350))
                    beep(ToneGenerator.TONE_PROP_BEEP2, 700)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION") // VibratorManager is Android 12 and up only.
    private fun buzz(pattern: LongArray) {
        try {
            val vibrator = context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator ?: return
            if (!vibrator.hasVibrator()) return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1))
            } else {
                vibrator.vibrate(pattern, -1)
            }
        } catch (_: Exception) {
            // The beep and the screen still say it.
        }
    }

    private fun beep(tone: Int, millis: Int) {
        try {
            val sound = ToneGenerator(AudioManager.STREAM_MUSIC, 90)
            sound.startTone(tone, millis)
            main.postDelayed({ sound.release() }, millis + 200L)
        } catch (_: RuntimeException) {
            // No sound to be had just now: the buzz and the screen still say it.
        }
    }
}
