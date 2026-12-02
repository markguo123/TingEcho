package com.shangjin.thoughtecho

import android.content.Context
import android.media.MediaRecorder
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

internal class NoteAudioRecorder(private val context: Context) {
    private var recorder: MediaRecorder? = null
    private var output: File? = null

    private var channel: MethodChannel? = null

    fun register(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "tingecho/note_audio")
        channel?.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start" -> {
                        start()
                        result.success(null)
                    }
                    "stop" -> result.success(stop())
                    "cancel" -> {
                        cancel()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                cancel()
                result.error("NOTE_AUDIO_FAILED", null, null)
            }
        }
    }

    fun unregister() {
        channel?.setMethodCallHandler(null)
        channel = null
        cancel()
    }

    @Suppress("DEPRECATION")
    private fun start() {
        check(recorder == null)
        val file = File.createTempFile("recording_", ".m4a", context.cacheDir)
        output = file
        val mediaRecorder = if (android.os.Build.VERSION.SDK_INT >= 31) {
            MediaRecorder(context)
        } else {
            MediaRecorder()
        }
        recorder = mediaRecorder
        mediaRecorder.setAudioSource(MediaRecorder.AudioSource.MIC)
        mediaRecorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
        mediaRecorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
        mediaRecorder.setOutputFile(file.absolutePath)
        mediaRecorder.prepare()
        mediaRecorder.start()
    }

    private fun stop(): String {
        val active = checkNotNull(recorder)
        val file = checkNotNull(output)
        active.stop()
        active.release()
        recorder = null
        check(file.length() > 0)
        output = null
        return file.absolutePath
    }

    fun cancel() {
        val active = recorder
        recorder = null
        runCatching { active?.release() }
        output?.delete()
        output = null
    }
}
