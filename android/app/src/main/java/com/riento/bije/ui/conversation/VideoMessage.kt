package com.riento.bije.ui.conversation

import android.Manifest
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.OptIn
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.graphics.scale
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.effect.Presentation
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.transformer.AudioEncoderSettings
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.InAppMp4Muxer
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import androidx.media3.ui.PlayerView
import com.riento.bije.BijeApplication
import com.riento.bije.kit.model.VideoDto
import com.riento.bije.kit.net.MediaAuth
import com.riento.bije.kit.presentation.BubbleImageSize
import com.riento.bije.kit.presentation.UploadProgress
import com.riento.bije.kit.presentation.VideoRules
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRow
import com.riento.bije.ui.components.LocalMediaBaseUrl
import com.riento.bije.ui.components.MediaImage
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Radius
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import java.io.ByteArrayOutputStream
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * A video chosen in the composer (spec 2026-11-12-video-messages-design.md): what the probe read, its poster, and,
 * once compressed, the MP4 to send. One item waits at a time (photo, video or file).
 */
data class PendingVideo(
    val source: Uri,
    val probe: VideoProbe,
    /** The poster's JPEG, or null when no picture could be read. */
    val poster: ByteArray?,
    /** The compressed MP4 in the cache, null while « Préparation… ». */
    val prepared: File? = null,
) {
    val isReady get() = prepared != null

    /** What the pending bubble and the send say of it: the compressed size as shown, its weight, its poster. */
    fun dto(file: File): VideoDto {
        val size = VideoRules.targetSize(probe.width, probe.height)
        return VideoDto(probe.durationMs, size.width, size.height, file.length(), "video/mp4", poster = poster != null)
    }

    override fun equals(other: Any?) =
        other is PendingVideo && other.source == source && other.prepared == prepared && other.poster.contentEquals(poster)

    override fun hashCode() = source.hashCode()
}

/** A video's length and size as shown (rotation applied), 0 when unknown. */
data class VideoProbe(val durationMs: Long, val width: Int, val height: Int)

/** Raised when the app cannot read the chosen video. */
class UnreadableVideoException : Exception(VideoRules.UNREADABLE)

/**
 * Before the send: [probe] (length, size, rotation, by `MediaMetadataRetriever`), [poster] (the picture at 0.5 s, its
 * longest side at most 1280, JPEG) and [compress] (media3 Transformer: H.264 about 2 Mbit/s, AAC 128 kbit/s, longest
 * side at most 1280, `moov` first).
 */
object VideoPreparer {
    /** Throws [UnreadableVideoException] when the file has no readable video track. */
    fun probe(context: Context, uri: Uri): VideoProbe = retriever(context, uri) { r ->
        if (r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) != "yes") throw UnreadableVideoException()
        val duration = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: throw UnreadableVideoException()
        val width = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
        val height = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
        val rotation = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
        val shown = VideoRules.displaySize(width, height, rotation)
        VideoProbe(duration, shown.width, shown.height)
    }

    /** The poster's JPEG; null when no picture could be read (the video then leaves without one). */
    fun poster(context: Context, uri: Uri, probe: VideoProbe): ByteArray? = retriever(context, uri) { r ->
        val at = VideoRules.posterTimeUs(probe.durationMs)
        val target = VideoRules.targetSize(probe.width.coerceAtLeast(2), probe.height.coerceAtLeast(2))
        // The frames come with the rotation applied, as the probe's size.
        val frame = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1 && probe.width > 0 && probe.height > 0) {
            r.getScaledFrameAtTime(at, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, target.width, target.height)
        } else {
            r.getFrameAtTime(at, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
        }) ?: return@retriever null
        val fitted = VideoRules.targetSize(frame.width, frame.height)
        val scaled = if (fitted.width < frame.width) frame.scale(fitted.width, fitted.height) else frame
        ByteArrayOutputStream().use { out ->
            scaled.compress(Bitmap.CompressFormat.JPEG, 85, out)
            out.toByteArray()
        }
    }

    /**
     * Compresses [uri] into [output]; cancelling the coroutine cancels the export. Throws [ExportException] on failure.
     * Call from the main thread: Transformer needs a looper.
     */
    @OptIn(UnstableApi::class)
    suspend fun compress(context: Context, uri: Uri, probe: VideoProbe, output: File) {
        output.parentFile?.mkdirs()
        output.delete()
        val target = VideoRules.targetSize(probe.width.coerceAtLeast(2), probe.height.coerceAtLeast(2))
        val effects = Effects(emptyList(), listOf(Presentation.createForShortSide(minOf(target.width, target.height))))
        val item = EditedMediaItem.Builder(MediaItem.fromUri(uri)).setEffects(effects).build()
        val encoders = DefaultEncoderFactory.Builder(context.applicationContext)
            .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(VideoRules.VIDEO_BIT_RATE).build())
            .setRequestedAudioEncoderSettings(AudioEncoderSettings.Builder().setBitrate(VideoRules.AUDIO_BIT_RATE).build())
            .setEnableFallback(true)
            .build()
        suspendCancellableCoroutine { continuation ->
            val transformer = Transformer.Builder(context.applicationContext)
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .setEncoderFactory(encoders)
                .setMuxerFactory(InAppMp4Muxer.Factory().setAttemptStreamableOutputEnabled(true))
                .addListener(object : Transformer.Listener {
                    override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                        if (continuation.isActive) continuation.resume(Unit)
                    }

                    override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                        if (continuation.isActive) continuation.resumeWithException(exportException)
                    }
                })
                .build()
            // Transformer is used on the thread that built it (its application looper).
            continuation.invokeOnCancellation {
                android.os.Handler(transformer.applicationLooper).post {
                    transformer.cancel()
                    output.delete()
                }
            }
            transformer.start(item, output.absolutePath)
        }
    }

    private fun <T> retriever(context: Context, uri: Uri, block: (MediaMetadataRetriever) -> T): T {
        val r = MediaMetadataRetriever()
        try {
            try {
                r.setDataSource(context, uri)
            } catch (e: RuntimeException) {
                throw UnreadableVideoException()
            }
            return block(r)
        } finally {
            runCatching { r.release() }
        }
    }

    /** The compressed video moved (or copied) into the app's own storage, where the outbox reads it until sent. */
    fun keepForOutbox(context: Context, prepared: File): File {
        val dir = outboxDir(context).apply { mkdirs() }
        val kept = File(dir, "${java.util.UUID.randomUUID()}.mp4")
        if (!prepared.renameTo(kept)) {
            prepared.copyTo(kept, overwrite = true)
            prepared.delete()
        }
        return kept
    }

    /** Where queued videos wait (not the cache: the system may empty it before the send). */
    fun outboxDir(context: Context) = File(context.filesDir, "outbox-videos")

    /** Where the video being prepared is written; emptied when another one is chosen. */
    fun preparationDir(context: Context) = File(context.cacheDir, "video-prep")

    /** Where a video shared from another app is compressed (#356), apart from the composer's. */
    fun sharePreparationDir(context: Context) = File(context.cacheDir, "share-video-prep")
}

/** « 1:05 » on a dark pill, bottom left of a poster; [text] in its place while the video is sent (« 42 % »). */
@Composable
fun VideoDurationPill(durationMs: Long?, modifier: Modifier = Modifier, text: String? = null) {
    val shown = text ?: durationMs?.let(VideoRules::duration) ?: return
    Text(
        shown, color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
        modifier = modifier.background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(6.dp)).padding(horizontal = 6.dp, vertical = 2.dp)
            .clearAndSetSemantics {},
    )
}

/** A white ▶︎ on a dark translucent disc, at the center of a video's poster. */
@Composable
fun VideoPlayMark(modifier: Modifier = Modifier, size: Dp = 48.dp) {
    Box(modifier.size(size).background(Color.Black.copy(alpha = 0.5f), CircleShape), contentAlignment = Alignment.Center) {
        Icon(Icons.Filled.PlayArrow, null, Modifier.size(size * 0.6f), tint = Color.White)
    }
}

@Composable
private fun rememberJpeg(jpeg: ByteArray?): ImageBitmap? {
    // Keyed by size: a new emission of the same bytes does not decode again.
    val bitmap by produceState<ImageBitmap?>(null, jpeg?.size) {
        value = jpeg?.let { bytes -> withContext(Dispatchers.Default) { BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap() } }
    }
    return bitmap
}

/** The video chosen but not sent yet, above the field: its poster, its length, ✕, and « Préparation… » while compressed. */
@Composable
fun PendingVideoBar(video: PendingVideo, onRemove: () -> Unit) {
    val poster = rememberJpeg(video.poster)
    Box(Modifier.padding(start = Spacing.l, top = Spacing.m, bottom = Spacing.xs).testTag("composer.pendingVideo")) {
        Box(
            Modifier.size(96.dp).clip(RoundedCornerShape(Radius.bubble)).background(Color(0xFF2B2B2B))
                .semantics { contentDescription = "Vidéo à envoyer, ${VideoRules.duration(video.probe.durationMs)}" },
        ) {
            poster?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
            VideoDurationPill(video.probe.durationMs, Modifier.align(Alignment.BottomStart).padding(4.dp))
            if (!video.isReady) {
                Column(
                    Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.5f)).testTag("composer.pendingVideo.preparing"),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
                ) {
                    CircularProgressIndicator(Modifier.size(24.dp), color = Color.White, strokeWidth = 2.dp)
                    Text(VideoRules.PREPARING, color = Color.White, fontSize = 11.sp, modifier = Modifier.padding(top = 4.dp))
                }
            }
        }
        Box(
            Modifier.align(Alignment.TopEnd).offset(x = 12.dp, y = (-12).dp).size(Sizes.minTapTarget)
                .clickable(onClick = onRemove).testTag("composer.pendingVideo.remove")
                .semantics { contentDescription = "Retirer la vidéo" },
            contentAlignment = Alignment.Center,
        ) {
            Box(Modifier.size(26.dp).background(Color.Black.copy(alpha = 0.65f), CircleShape), contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Close, null, Modifier.size(16.dp), tint = Color.White)
            }
        }
    }
}

/**
 * A video in a bubble: its poster at its proportions (photo bounds; 16:9 when unknown), a ▶︎, its length. Being sent:
 * the local poster and, during `POST /media`, a ring that fills with « 42 % » in the pill (#355); before the first
 * byte and once everything is sent (the server's answer, then the message), a spinner. Without a poster: dark grey.
 * [isSaved]: « Déjà enregistrée » (#358).
 */
@Composable
fun VideoBubble(row: MessageRow, upload: UploadProgress?, isSaved: Boolean, onOpen: (String) -> Unit) {
    val message = row.message
    val video = message.video
    val (width, height) = video?.let { BubbleImageSize.fitted(it.width, it.height) }
        ?: (Sizes.thumbnailMaxWidth.value to Sizes.thumbnailMaxWidth.value / VideoRules.aspect(0, 0))
    val mediaId = message.mediaId
    val sending = message.status == DeliveryStatus.PENDING
    val playable = mediaId != null && message.status == DeliveryStatus.SENT
    val pendingPoster = rememberJpeg(row.pendingImage)
    // The ring only while bytes go out; null before the first one (or after a relaunch) and once all are sent.
    val uploading = upload?.takeIf { sending && !it.isComplete }
    Box(
        Modifier.size(width.dp, height.dp).clip(RoundedCornerShape(Radius.thumbnail)).background(Color(0xFF2B2B2B))
            .then(if (playable) Modifier.clickable { onOpen(mediaId!!) } else Modifier)
            .semantics {
                contentDescription = VideoRules.spoken(video?.durationMs, "") + when {
                    uploading != null -> ", envoi ${VideoRules.uploadLabel(uploading.percent)}"
                    playable -> ", toucher pour lire"
                    else -> ""
                }
            }
            .testTag("bubble.video"),
        contentAlignment = Alignment.Center,
    ) {
        when {
            pendingPoster != null -> Image(pendingPoster, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            playable && video?.poster == true -> MediaImage(mediaId!!, thumbnail = true, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        }
        when {
            uploading != null -> Box(Modifier.testTag("bubble.video.progress")) { UploadRing(uploading.fraction) }
            sending -> Box(Modifier.size(48.dp).background(Color.Black.copy(alpha = 0.5f), CircleShape), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(Modifier.size(28.dp).testTag("bubble.video.sending"), color = Color.White, strokeWidth = 2.dp)
            }
            else -> VideoPlayMark()
        }
        VideoDurationPill(
            video?.durationMs, Modifier.align(Alignment.BottomStart).padding(6.dp).testTag("bubble.video.pill"),
            text = uploading?.let { VideoRules.uploadLabel(it.percent) },
        )
        if (isSaved && playable) SavedBadge(Modifier.align(Alignment.TopEnd).padding(6.dp))
    }
}

/**
 * The video full screen, playing at once (spec 2026-11-12): ExoPlayer streams `GET /media/{id}` with the Bearer header
 * (partial requests), the system's controls (`PlayerView`); ✕, back or a pull down (#357) closes, « Enregistrer » saves
 * in « Téléchargements ».
 */
@OptIn(UnstableApi::class)
@Composable
fun VideoPlayerDialog(mediaId: String, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val base = LocalMediaBaseUrl.current
    val save = rememberVideoSaver()
    val player = remember(mediaId) {
        val url = base?.let { MediaAuth.url(it, mediaId, thumbnail = false) }
        val token = base?.let { (context.applicationContext as? BijeApplication)?.services?.liveFor(it)?.tokens?.token() }
        // The token goes only to /media/ on the server's own origin.
        val bearer = token?.takeIf { url != null && base != null && MediaAuth.shouldAuthorize(url, base) }
        val http = DefaultHttpDataSource.Factory()
            .setDefaultRequestProperties(bearer?.let { mapOf("Authorization" to "Bearer $it") } ?: emptyMap())
        ExoPlayer.Builder(context).setMediaSourceFactory(DefaultMediaSourceFactory(http)).build().apply {
            addListener(object : Player.Listener {
                override fun onPlayerError(error: PlaybackException) {
                    Toast.makeText(context, VideoRules.PLAYBACK_FAILED, Toast.LENGTH_LONG).show()
                }
            })
            if (url != null && VALID_MEDIA_ID.matches(mediaId)) {
                setMediaItem(MediaItem.fromUri(url))
                prepare()
                playWhenReady = true
            }
        }
    }
    DisposableEffect(player) { onDispose { player.release() } }
    val pull = remember { Animatable(0f) }
    val scope = rememberCoroutineScope()
    Dialog(onDismiss, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(
            Modifier.fillMaxSize().background(Color.Black).testTag("videoPlayer")
                .pointerInput(Unit) {
                    pullToClose(
                        onPull = { scope.launch { pull.snapTo(it) } },
                        onRelease = { pulled ->
                            if (VideoRules.closesOnPull(pulled / density)) onDismiss() else scope.launch { pull.animateTo(0f, tween(200)) }
                        },
                    )
                },
        ) {
            AndroidView(
                factory = { PlayerView(it).apply { this.player = player; setShowSubtitleButton(false) } },
                modifier = Modifier.fillMaxSize().graphicsLayer { translationY = pull.value },
            )
            val buttons = IconButtonDefaults.iconButtonColors(containerColor = Color.Black.copy(alpha = 0.6f), contentColor = Color.White)
            IconButton(
                { save(mediaId) }, colors = buttons,
                modifier = Modifier.align(Alignment.TopStart).systemBarsPadding().padding(Spacing.s).testTag("videoPlayer.save")
                    .semantics { contentDescription = "Enregistrer la vidéo" },
            ) { Icon(MenuIcons.save, null, tint = Color.White) }
            IconButton(
                onDismiss, colors = buttons,
                modifier = Modifier.align(Alignment.TopEnd).systemBarsPadding().padding(Spacing.s).semantics { contentDescription = "Fermer" },
            ) { Icon(Icons.Filled.Close, null, tint = Color.White) }
        }
    }
}

private val VALID_MEDIA_ID = Regex("[A-Za-z0-9_-]+")

/** The bottom of the player where `PlayerView` draws its controls (seek bar, buttons): their touches stay theirs. */
private val PLAYER_CONTROLS_ZONE = 120.dp

/**
 * A pull down of the player (#357), seen before `PlayerView` (initial pass): once a drag passes the touch slop downward
 * and mostly vertical ([VideoRules.pull]), it is the pull's (the view gets a cancel) and [onPull] follows it in pixels;
 * on release, [onRelease] gets the last pull. A tap, a sideways or upward drag and the controls' zone stay the player's.
 */
internal suspend fun PointerInputScope.pullToClose(onPull: (Float) -> Unit, onRelease: (Float) -> Unit) {
    val controls = PLAYER_CONTROLS_ZONE.toPx()
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        if (down.position.y > size.height - controls) return@awaitEachGesture
        var pulling = false
        var pulled = 0f
        while (true) {
            val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id } ?: break
            if (!change.pressed) break
            val moved = change.position - down.position
            if (!pulling) {
                if (moved.getDistance() < viewConfiguration.touchSlop) continue
                if (VideoRules.pull(moved.x, moved.y) == 0f) return@awaitEachGesture
                pulling = true
            }
            change.consume()
            pulled = VideoRules.pull(moved.x, moved.y)
            onPull(pulled)
        }
        if (pulling) onRelease(pulled)
    }
}

/**
 * « Enregistrer la vidéo »: `GET /media/{id}` downloaded into the cache, then copied in « Téléchargements » as
 * `video.mp4` (the system numbers a name already taken). Android 9 and older need the storage permission first.
 */
@Composable
fun rememberVideoSaver(): (mediaId: String) -> Unit {
    val context = LocalContext.current
    val baseUrl = LocalMediaBaseUrl.current
    val scope = rememberCoroutineScope()
    var waiting by remember { mutableStateOf<String?>(null) }

    fun save(mediaId: String) {
        val base = baseUrl ?: return
        scope.launch {
            val message = try {
                val services = (context.applicationContext as BijeApplication).services
                val local = FileOpener.cachedFile(context, mediaId, "video.mp4")
                if (!local.exists()) services.downloadMedia(base, mediaId, local)
                withContext(Dispatchers.IO) { FileOpener.saveToDownloads(context, local, "video/mp4") }
                "Enregistrée dans Téléchargements"
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                "Impossible d'enregistrer la vidéo."
            }
            Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
        }
    }

    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val mediaId = waiting
        waiting = null
        if (mediaId == null) return@rememberLauncherForActivityResult
        if (granted) save(mediaId) else Toast.makeText(context, "Impossible d'enregistrer la vidéo.", Toast.LENGTH_LONG).show()
    }

    return { mediaId ->
        if (PhotoSaver.needsPermission(context)) {
            waiting = mediaId
            permission.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE)
        } else {
            save(mediaId)
        }
    }
}
