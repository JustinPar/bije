package com.riento.bije.ui.conversation

import android.content.Context
import androidx.annotation.OptIn
import androidx.compose.runtime.compositionLocalOf
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import com.riento.bije.kit.net.MediaAuth
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/** What the bubbles read (#14): which voice message plays, where, and which audio files are gone. */
data class VoicePlayback(
    val currentId: String? = null,
    val isPlaying: Boolean = false,
    val positionMs: Long = 0,
    /** Media whose file the server no longer has (410), learnt while playing. */
    val expired: Set<String> = emptySet(),
    /** A take is being recorded: bubbles do not play meanwhile. */
    val blocked: Boolean = false,
)

val LocalVoicePlayback = compositionLocalOf { VoicePlayback() }

/**
 * Plays the voice messages of one conversation, one at a time (#14): Media3 ExoPlayer streams
 * `GET /media/{id}` with the Bearer header and partial requests (`Range`). Main thread only.
 */
@OptIn(UnstableApi::class)
class VoicePlayer(context: Context, private val serverUrl: String, private val token: () -> String?) {
    private val _state = MutableStateFlow(VoicePlayback())
    val state: StateFlow<VoicePlayback> = _state.asStateFlow()
    private val _errors = MutableSharedFlow<String>(extraBufferCapacity = 1)
    /** « Impossible de lire ce vocal. », shown once by the screen. */
    val errors: SharedFlow<String> = _errors

    private val http = DefaultHttpDataSource.Factory()
    private val exo = ExoPlayer.Builder(context).setMediaSourceFactory(DefaultMediaSourceFactory(http)).build().apply {
        // Speech: takes the audio focus while playing, lets it go on stop (so never held during a recording).
        setAudioAttributes(AudioAttributes.Builder().setContentType(C.AUDIO_CONTENT_TYPE_SPEECH).setUsage(C.USAGE_MEDIA).build(), true)
        setHandleAudioBecomingNoisy(true)
        addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                _state.update { it.copy(isPlaying = isPlaying) }
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_ENDED) stop()
            }

            override fun onPlayerError(error: PlaybackException) {
                val id = _state.value.currentId ?: return
                if (isGone(error)) _state.update { it.copy(expired = it.expired + id) } else _errors.tryEmit("Impossible de lire ce vocal.")
                stop()
            }
        })
    }

    /** Set by the screen while a take is being recorded: nothing starts, bubbles look disabled. */
    var isBlocked: Boolean
        get() = _state.value.blocked
        set(value) = _state.update { it.copy(blocked = value) }

    /** ▶︎ / ⏸ of a bubble. */
    fun toggle(mediaId: String) {
        if (isBlocked) return
        if (_state.value.currentId == mediaId) {
            // playWhenReady, not isPlaying: a tap while buffering pauses too.
            if (exo.playWhenReady) exo.pause() else exo.play()
        } else {
            play(mediaId, 0)
        }
    }

    /** A tap on the bar: moves the current message there, or starts another one from there. */
    fun seek(mediaId: String, fraction: Double, durationMs: Long) {
        if (isBlocked) return
        val target = (durationMs * fraction.coerceIn(0.0, 1.0)).toLong()
        if (_state.value.currentId == mediaId) {
            exo.seekTo(target)
            _state.update { it.copy(positionMs = target) }
        } else {
            play(mediaId, target)
        }
    }

    /** The position, read about every 200 ms by the screen while something plays. */
    fun tick() {
        if (_state.value.currentId != null) _state.update { it.copy(positionMs = exo.currentPosition) }
    }

    fun stop() {
        exo.stop()
        exo.clearMediaItems()
        _state.update { it.copy(currentId = null, isPlaying = false, positionMs = 0) }
    }

    fun release() {
        stop()
        exo.release()
    }

    private fun play(mediaId: String, startMs: Long) {
        exo.stop()
        if (!VALID_ID.matches(mediaId)) {
            _errors.tryEmit("Impossible de lire ce vocal.")
            stop()
            return
        }
        val url = MediaAuth.url(serverUrl, mediaId, thumbnail = false)
        // The token goes only to /media/ on the server's own origin, and nowhere else. No disk cache: nothing outlives the session.
        val bearer = token()?.takeIf { MediaAuth.shouldAuthorize(url, serverUrl) }
        http.setDefaultRequestProperties(bearer?.let { mapOf("Authorization" to "Bearer $it") } ?: emptyMap())
        exo.setMediaItem(MediaItem.fromUri(url), startMs)
        exo.prepare()
        exo.play()
        _state.update { it.copy(currentId = mediaId, positionMs = startMs) }
    }

    private fun isGone(error: PlaybackException): Boolean =
        generateSequence<Throwable>(error) { it.cause }.any { it is HttpDataSource.InvalidResponseCodeException && it.responseCode == 410 }

    private companion object {
        val VALID_ID = Regex("[A-Za-z0-9_-]+")
    }
}
