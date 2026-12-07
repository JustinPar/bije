package com.riento.bije.ui.conversation

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay

/** One emoji a double tap just put on a bubble (#131); a new [id] pops again. */
data class ShownPop(val id: Long, val emoji: String)

/**
 * The emoji a double tap just put on a bubble (#131), as on the iPhone (`ReactionPop`): it springs up
 * over the bubble, grows a little, then floats up and fades. Decoration only: not touched, not read.
 * [onDone] once it is gone.
 */
@Composable
fun ReactionPop(pop: ShownPop, onDone: () -> Unit, modifier: Modifier = Modifier) {
    val scale = remember(pop.id) { Animatable(0.2f) }
    val alpha = remember(pop.id) { Animatable(0f) }
    val lift = remember(pop.id) { Animatable(6f) }
    LaunchedEffect(pop.id) {
        coroutineScope {
            val grow = async { scale.animateTo(1f, spring(dampingRatio = 0.5f, stiffness = Spring.StiffnessMediumLow)) }
            val show = async { alpha.animateTo(1f, tween(120)); lift.animateTo(0f, tween(150)) }
            grow.await()
            show.await()
        }
        delay(250)
        coroutineScope {
            val out = listOf(
                async { scale.animateTo(1.15f, tween(300)) },
                async { alpha.animateTo(0f, tween(300)) },
                async { lift.animateTo(-18f, tween(300)) },
            )
            out.forEach { it.await() }
        }
        onDone()
    }
    Text(
        pop.emoji,
        modifier
            .graphicsLayer {
                scaleX = scale.value
                scaleY = scale.value
                this.alpha = alpha.value
                translationY = lift.value * density
            }
            .testTag("bubble.reactionPop")
            .clearAndSetSemantics {},
        fontSize = 44.sp,
        style = TextStyle(shadow = Shadow(Color.Black.copy(alpha = 0.18f), Offset(0f, 4f), 12f)),
    )
}
