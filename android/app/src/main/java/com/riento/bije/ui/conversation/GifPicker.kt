package com.riento.bije.ui.conversation

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import coil3.compose.LocalPlatformContext
import coil3.decode.BitmapFactoryDecoder
import coil3.request.ImageRequest
import com.riento.bije.R
import com.riento.bije.kit.model.GifItem
import com.riento.bije.kit.model.GifPage
import com.riento.bije.kit.net.MediaAuth
import com.riento.bije.kit.presentation.GifText
import com.riento.bije.kit.session.GifSearch
import com.riento.bije.ui.components.LocalMediaBaseUrl
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing

/** One decoder for every still request. */
private val stillDecoder = BitmapFactoryDecoder.Factory()

/** An animated image, playing or on its first frame (BitmapFactory decodes the first frame only) (#13). */
@Composable
fun GifImage(model: Any, playing: Boolean, modifier: Modifier, contentDescription: String? = null, key: Any? = null) {
    val context = LocalPlatformContext.current
    // [key] names the image when [model] has no stable identity (the bytes of a GIF being sent): without it every new
    // ByteArray would rebuild the request and reload the image.
    val identity = key ?: model
    val request = remember(identity, playing) {
        ImageRequest.Builder(context).data(model).apply {
            // The decoder is not part of Coil's cache key: a still frame gets its own memory key, or it would freeze the playing one.
            if (!playing) {
                decoderFactory(stillDecoder)
                memoryCacheKey("$identity#still")
            } else if (key != null) {
                memoryCacheKey("$key#play")
            }
        }.build()
    }
    AsyncImage(request, contentDescription, modifier, contentScale = ContentScale.Crop)
}

/** The GIF picker in a bottom sheet (#13). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GifPickerSheet(load: suspend (String, Int) -> GifPage, onPick: (GifItem) -> Unit, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss) {
        GifPickerContent(load, onPick, onDismiss)
    }
}

/**
 * « Rechercher sur KLIPY » with the « Powered by KLIPY » logo beside it, the trends without text, 2 columns that
 * load the next page near the end. The previews play, even with « Supprimer les animations ».
 */
@Composable
fun GifPickerContent(load: suspend (String, Int) -> GifPage, onPick: (GifItem) -> Unit, onClose: () -> Unit) {
    val scope = rememberCoroutineScope()
    val search = remember { GifSearch(scope, load = load) }
    val state by search.state.collectAsStateWithLifecycle()
    var text by rememberSaveable { mutableStateOf("") }
    // A double tap must not send twice: only the first pick counts.
    var picked by remember { mutableStateOf(false) }
    val base = LocalMediaBaseUrl.current
    LaunchedEffect(Unit) { if (text.isBlank()) search.start() else search.search(text) }
    Column(Modifier.fillMaxWidth().padding(bottom = Spacing.s)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = Spacing.s), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(
                text, { text = it; search.search(it) }, Modifier.weight(1f).testTag("gif.search"),
                placeholder = { Text(GifText.SEARCH_PLACEHOLDER) }, singleLine = true,
            )
            Spacer(Modifier.width(Spacing.s))
            // The logo's viewBox is 2335.63 × 396.67: 14 dp high, its width follows.
            Image(
                painterResource(R.drawable.powered_by_klipy), GifText.ATTRIBUTION,
                Modifier.height(14.dp).aspectRatio(2335.63f / 396.67f).testTag("gif.attribution"),
            )
        }
        when {
            state.phase == GifSearch.Phase.UNAVAILABLE -> GifMessage(GifText.UNAVAILABLE)
            state.phase == GifSearch.Phase.EMPTY -> GifMessage(GifText.NO_RESULTS)
            state.phase == GifSearch.Phase.LOADING && state.items.isEmpty() ->
                Box(Modifier.fillMaxWidth().height(200.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            else -> LazyVerticalGrid(
                GridCells.Fixed(2), Modifier.fillMaxWidth().heightIn(max = 560.dp).testTag("gif.grid"),
                contentPadding = PaddingValues(Spacing.s),
                horizontalArrangement = Arrangement.spacedBy(4.dp), verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                items(state.items, key = { it.id }) { item ->
                    LaunchedEffect(item.id) { search.loadMore(item) }
                    Box(
                        Modifier.aspectRatio(1f).clip(RoundedCornerShape(6.dp)).background(Bije.palette.placeholder)
                            .clickable { if (!picked) { picked = true; onPick(item); onClose() } }
                            .semantics { contentDescription = GifText.cellLabel(item) }
                            .testTag("gif.cell.${item.id}"),
                    ) {
                        if (base != null) GifImage(MediaAuth.gifPreviewUrl(base, item.id), true, Modifier.fillMaxSize())
                    }
                }
            }
        }
    }
}

@Composable
private fun GifMessage(text: String) {
    Box(Modifier.fillMaxWidth().height(200.dp).testTag("gif.message"), contentAlignment = Alignment.Center) {
        Text(text, color = Bije.palette.secondaryText)
    }
}
