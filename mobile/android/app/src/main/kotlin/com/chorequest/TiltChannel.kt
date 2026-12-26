package com.chorequest

import android.content.Context
import android.view.OrientationEventListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

/**
 * Which way up the phone is while a quest is watched: degrees clockwise from
 * upright, 0 to 359. The screen stays locked upright, so nothing else says
 * that the phone lies on its side on a head strap and that its pictures must
 * be turned. Read from the phone's own motion sensor, which needs no
 * permission, and only while someone listens. Nothing is sent while the phone
 * lies flat, when Android cannot tell.
 */
class TiltChannel(private val context: Context, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private var listener: OrientationEventListener? = null

    init {
        EventChannel(messenger, "com.chorequest/tilt").setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stop()
        listener = object : OrientationEventListener(context) {
            override fun onOrientationChanged(orientation: Int) {
                if (orientation != ORIENTATION_UNKNOWN) events.success(orientation)
            }
        }.also { if (it.canDetectOrientation()) it.enable() }
    }

    override fun onCancel(arguments: Any?) = stop()

    fun stop() {
        listener?.disable()
        listener = null
    }
}
