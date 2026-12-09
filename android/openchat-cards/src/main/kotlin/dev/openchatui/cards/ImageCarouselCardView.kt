package dev.openchatui.cards

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import dev.openchatui.models.ImageCarouselPayload
import dev.openchatui.ui.foundation.CapabilityCard
import dev.openchatui.ui.foundation.CapabilityCardHeader
import dev.openchatui.ui.foundation.CapabilityRemoteImage
import dev.openchatui.ui.foundation.CapabilityViewContext
import dev.openchatui.ui.foundation.FloatingCircleButton
import dev.openchatui.ui.foundation.LocalChatTheme
import dev.openchatui.ui.foundation.OpenChatIcons
import dev.openchatui.ui.foundation.bodyStyle
import dev.openchatui.ui.foundation.canvasColor
import dev.openchatui.ui.foundation.captionStyle
import dev.openchatui.ui.foundation.mutedTextColor
import dev.openchatui.ui.foundation.primaryTextColor
import dev.openchatui.ui.foundation.secondaryTextColor

/** Horizontal row of image tiles with source domains. Tapping one opens a zoomable full-screen lightbox. */
@Composable
public fun ImageCarouselCardView(payload: ImageCarouselPayload, @Suppress("UNUSED_PARAMETER") context: CapabilityViewContext) {
    val theme = LocalChatTheme.current
    var lightbox by remember { mutableStateOf<Int?>(null) }
    val title = payload.title?.takeIf { it.isNotEmpty() }
    CapabilityCard(padding = 0.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (title != null) {
                CapabilityCardHeader(
                    title = title,
                    icon = Icons.Outlined.PhotoLibrary,
                    subtitle = CardText.count(payload.images.size, "image", "images"),
                    modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp),
                )
            }
            Row(
                Modifier
                    .horizontalScroll(rememberScrollState())
                    .padding(start = 16.dp, end = 16.dp, top = if (title == null) 16.dp else 0.dp, bottom = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                payload.images.forEachIndexed { index, image ->
                    Column(
                        Modifier
                            .width(220.dp)
                            .clickable(role = Role.Button, onClickLabel = "Open the image full screen") { lightbox = index }
                            .semantics { contentDescription = image.altText ?: image.caption ?: "Image ${index + 1}" },
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        CapabilityRemoteImage(image.url, Modifier.size(220.dp, 150.dp).clip(RoundedCornerShape(14.dp)), maxEdgePx = 640)
                        image.caption?.takeIf { it.isNotEmpty() }?.let {
                            Text(it, style = theme.captionStyle.copy(color = theme.primaryTextColor), maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        Text(
                            CardText.domain(image.sourceUrl ?: image.url),
                            style = theme.captionStyle.copy(color = theme.mutedTextColor),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
    lightbox?.let { index -> ImageLightbox(payload.images, index) { lightbox = null } }
}

/** Full-screen image viewer: swipe between images, pinch or double-tap to zoom. */
@Composable
internal fun ImageLightbox(images: List<ImageCarouselPayload.Image>, initialIndex: Int, onDismiss: () -> Unit) {
    val theme = LocalChatTheme.current
    val pager = rememberPagerState(initialPage = initialIndex.coerceIn(0, maxOf(images.size - 1, 0))) { images.size }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(theme.canvasColor)) {
            HorizontalPager(pager, Modifier.fillMaxSize()) { page -> ZoomableImage(images[page]) }
            FloatingCircleButton(
                icon = OpenChatIcons.Close,
                accessibilityLabel = "Close",
                onClick = onDismiss,
                size = 40.dp,
                modifier = Modifier.align(Alignment.TopEnd).safeDrawingPadding().padding(16.dp),
            )
            images.getOrNull(pager.currentPage)?.let { image ->
                Column(
                    Modifier.align(Alignment.BottomCenter).fillMaxWidth().safeDrawingPadding().padding(16.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    image.caption?.takeIf { it.isNotEmpty() }?.let { Text(it, style = theme.bodyStyle, textAlign = TextAlign.Center) }
                    Text(CardText.domain(image.sourceUrl ?: image.url), style = theme.captionStyle.copy(color = theme.secondaryTextColor))
                    if (images.size > 1) {
                        Text("${pager.currentPage + 1} of ${images.size}", style = theme.captionStyle.copy(color = theme.mutedTextColor))
                    }
                }
            }
        }
    }
}

/** An image that zooms with a pinch and toggles zoom with a double tap. */
@Composable
private fun ZoomableImage(image: ImageCarouselPayload.Image) {
    var scale by remember { mutableFloatStateOf(1f) }
    var offset by remember { mutableStateOf(Offset.Zero) }
    Box(
        Modifier
            .fillMaxSize()
            .pointerInput(Unit) {
                detectTapGestures(onDoubleTap = {
                    scale = if (scale > 1f) 1f else 2.5f
                    if (scale == 1f) offset = Offset.Zero
                })
            }
            .pointerInput(Unit) {
                // Only pinches and zoomed-in drags are handled here, so a one-finger swipe at 1x
                // still pages to the next image.
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false)
                    do {
                        val event = awaitPointerEvent()
                        if (event.changes.size > 1 || scale > 1f) {
                            scale = (scale * event.calculateZoom()).coerceIn(1f, 5f)
                            offset = if (scale > 1f) offset + event.calculatePan() else Offset.Zero
                            event.changes.forEach { if (it.positionChanged()) it.consume() }
                        }
                    } while (event.changes.any { it.pressed })
                }
            }
            .semantics { contentDescription = image.altText ?: image.caption ?: "Image. Double-tap to zoom." },
        contentAlignment = Alignment.Center,
    ) {
        CapabilityRemoteImage(
            image.url,
            Modifier
                .fillMaxWidth()
                .graphicsLayer {
                    scaleX = scale
                    scaleY = scale
                    translationX = offset.x
                    translationY = offset.y
                },
            contentScale = ContentScale.Fit,
            maxEdgePx = 2_048,
        )
    }
}
