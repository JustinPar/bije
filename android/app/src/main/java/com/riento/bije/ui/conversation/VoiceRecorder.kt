package com.riento.bije.ui.conversation

import android.content.Context
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.os.Build
import android.os.SystemClock
import com.riento.bije.kit.presentation.Voice
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import java.io.File

/** Where the composer's voice take stands (#14). */
data class VoiceTakeState(val phase: Phase = Phase.IDLE, val elapsedMs: Long = 0, val isListening: Boolean = false) {
    enum class Phase { IDLE, RECORDING, REVIEW }
}

/**
 * Records one voice message at a time (#14, iPhone `VoiceRecorder`): AAC in MPEG-4, mono, 44.1 kHz,
 * 48 kbit/s, stopped by itself at [Voice.MAX_MS]. « ⏸ » ends the take and keeps it for listening;
 * « Envoyer » hands its bytes over; « Supprimer » or leaving the conversation drops it.
 * The take lives in the cache directory and is deleted whenever it is dropped, sent or fails.
 * Main thread only (except the file read inside [finish]). RECORD_AUDIO must be granted before [start].
 */
class VoiceRecorder(private val context: Context) {
    private val _state = MutableStateFlow(VoiceTakeState())
    val state: StateFlow<VoiceTakeState> = _state.asStateFlow()
    private var recorder: MediaRecorder? = null
    private var listener: MediaPlayer? = null
    private var file: File? = null
    private var startedAt = 0L

    /** Throws when the microphone cannot be opened. */
    fun start() {
        discard()
        val output = File(context.cacheDir, "voice/voice-${System.currentTimeMillis()}.m4a").apply { parentFile?.mkdirs() }
        val r = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(context) else @Suppress("DEPRECATION") MediaRecorder()
        try {
            r.setAudioSource(MediaRecorder.AudioSource.MIC)
            r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            r.setAudioChannels(1)
            r.setAudioSamplingRate(44_100)
            r.setAudioEncodingBitRate(48_000)
            r.setMaxDuration(Voice.MAX_MS.toInt())
            r.setOnInfoListener { _, what, _ -> if (what == MediaRecorder.MEDIA_RECORDER_INFO_MAX_DURATION_REACHED) stopRecording() }
            r.setOnErrorListener { _, _, _ -> discard() }
            r.setOutputFile(output.absolutePath)
            r.prepare()
            r.start()
        } catch (e: Exception) {
            r.release()
            output.delete()
            throw e
        }
        recorder = r
        file = output
        startedAt = SystemClock.elapsedRealtime()
        _state.value = VoiceTakeState(VoiceTakeState.Phase.RECORDING)
    }

    /** The running time; the screen calls it about every 200 ms while recording. */
    fun tick() {
        val s = _state.value
        if (s.phase == VoiceTakeState.Phase.RECORDING) {
            _state.value = s.copy(elapsedMs = minOf(Voice.MAX_MS, SystemClock.elapsedRealtime() - startedAt))
        }
    }

    /** « ⏸ »: the take ends here and can be listened to. */
    fun pause() = stopRecording()

    /** « ▶︎ » / « ⏸ » once paused. */
    fun toggleListening() {
        val f = file ?: return
        if (_state.value.phase != VoiceTakeState.Phase.REVIEW) return
        val player = try {
            listener ?: MediaPlayer().apply {
                try {
                    setDataSource(f.absolutePath)
                    prepare()
                } catch (e: Exception) {
                    release()
                    throw e
                }
                setOnCompletionListener { _state.value = _state.value.copy(isListening = false) }
            }.also { listener = it }
        } catch (e: Exception) {
            return
        }
        if (player.isPlaying) player.pause() else player.start()
        _state.value = _state.value.copy(isListening = player.isPlaying)
    }

    /** A voice bubble started: the take's preview pauses (one playback at a time). */
    fun stopListening() {
        listener?.takeIf { it.isPlaying }?.pause()
        if (_state.value.isListening) _state.value = _state.value.copy(isListening = false)
    }

    /**
     * « Envoyer »: the take's bytes and length, null when shorter than [Voice.MIN_MS] (dropped).
     * Everything is released at once; the file is read off the main thread, then deleted.
     */
    suspend fun finish(): Pair<ByteArray, Long>? {
        stopRecording()
        val durationMs = _state.value.elapsedMs
        val taken = file
        file = null // [discard] must not delete it before it is read
        discard()
        if (taken == null) return null
        return withContext(Dispatchers.IO) {
            try {
                val bytes = taken.takeIf { it.exists() && it.length() > 0 }?.readBytes()
                if (bytes != null && Voice.isSendable(durationMs)) bytes to durationMs else null
            } finally {
                taken.delete()
            }
        }
    }

    /** « Supprimer », leaving the conversation, an error: nothing is kept. */
    fun discard() {
        listener?.release()
        listener = null
        recorder?.let { runCatching { it.stop() }; it.release() }
        recorder = null
        file?.delete()
        file = null
        _state.value = VoiceTakeState()
    }

    private fun stopRecording() {
        val r = recorder ?: return
        if (_state.value.phase != VoiceTakeState.Phase.RECORDING) return
        val elapsed = SystemClock.elapsedRealtime() - startedAt
        val stopped = runCatching { r.stop() }.isSuccess // fails when stopped right after starting: no usable take
        r.release()
        recorder = null
        val measured = if (stopped) file?.let(::durationOf) else 0L
        _state.value = VoiceTakeState(VoiceTakeState.Phase.REVIEW, minOf(Voice.MAX_MS, measured ?: elapsed))
    }

    private fun durationOf(f: File): Long? = runCatching {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(f.absolutePath)
            retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLong()
        } finally {
            retriever.release()
        }
    }.getOrNull()
}
