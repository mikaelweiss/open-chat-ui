package dev.openchatui.cards

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.openchatui.models.LinkPreviewPayload
import dev.openchatui.models.StepCardPayload
import dev.openchatui.ui.foundation.CapabilityCard
import dev.openchatui.ui.foundation.CapabilityCardHeader
import dev.openchatui.ui.foundation.CapabilityPillButton
import dev.openchatui.ui.foundation.CapabilityPillStyle
import dev.openchatui.ui.foundation.CapabilityRemoteImage
import dev.openchatui.ui.foundation.CapabilityShareItem
import dev.openchatui.ui.foundation.CapabilityViewContext
import dev.openchatui.ui.foundation.LocalChatTheme
import dev.openchatui.ui.foundation.OpenChatLinks
import dev.openchatui.ui.foundation.bodyStyle
import dev.openchatui.ui.foundation.capabilityCardRadius
import dev.openchatui.ui.foundation.captionStyle
import dev.openchatui.ui.foundation.cardFillColor
import dev.openchatui.ui.foundation.cardInsetColor
import dev.openchatui.ui.foundation.elevatedSurfaceColor
import dev.openchatui.ui.foundation.hairlineColor
import dev.openchatui.ui.foundation.mutedTextColor
import dev.openchatui.ui.foundation.primaryActionFill
import dev.openchatui.ui.foundation.primaryActionForeground
import dev.openchatui.ui.foundation.primaryTextColor
import dev.openchatui.ui.foundation.secondaryTextColor

/** One step at a time, with numbered step indicators, Back and Next, and "View all steps". */
@Composable
public fun StepWalkthroughCardView(payload: StepCardPayload, context: CapabilityViewContext) {
    val theme = LocalChatTheme.current
    var navigator by remember(payload) { mutableStateOf(StepNavigator(payload.steps.size)) }
    CapabilityCard {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            CapabilityCardHeader(
                title = payload.title,
                icon = Icons.AutoMirrored.Outlined.FormatListBulleted,
                subtitle = CardText.count(payload.steps.size, "step", "steps"),
            )
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                payload.steps.indices.forEach { index ->
                    val isCurrent = index == navigator.index
                    Box(
                        Modifier
                            .size(30.dp)
                            .clip(CircleShape)
                            .background(if (isCurrent) theme.primaryActionFill else theme.cardInsetColor)
                            .clickable(role = Role.Tab) { navigator = navigator.select(index) }
                            .semantics {
                                contentDescription = "Step ${index + 1}"
                                selected = isCurrent
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            "${index + 1}",
                            style = theme.captionStyle.copy(
                                fontWeight = FontWeight.SemiBold,
                                color = when {
                                    isCurrent -> theme.primaryActionForeground
                                    index < navigator.index -> theme.primaryTextColor
                                    else -> theme.mutedTextColor
                                },
                            ),
                        )
                    }
                }
            }
            payload.steps.getOrNull(navigator.index)?.let { step ->
                Column(
                    Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(theme.cardInsetColor)
                        .padding(14.dp)
                        .semantics(mergeDescendants = true) {},
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (step.imageUrl != null) {
                        CapabilityRemoteImage(step.imageUrl, Modifier.fillMaxWidth().height(150.dp).clip(RoundedCornerShape(12.dp)))
                    }
                    Text(navigator.positionText, style = theme.captionStyle.copy(fontWeight = FontWeight.SemiBold, color = theme.mutedTextColor))
                    Text(step.title, style = theme.bodyStyle.copy(fontWeight = FontWeight.SemiBold))
                    Text(step.detail, style = theme.bodyStyle(size = 15.0).copy(color = theme.secondaryTextColor))
                }
            }
            Row(Modifier.fillMaxWidth()) {
                CapabilityPillButton(
                    "Back",
                    onClick = { navigator = navigator.back() },
                    icon = Icons.AutoMirrored.Filled.ArrowBack,
                    style = CapabilityPillStyle.Outline,
                    enabled = navigator.canGoBack,
                )
                Spacer(Modifier.weight(1f))
                CapabilityPillButton("Next", onClick = { navigator = navigator.next() }, icon = Icons.AutoMirrored.Filled.ArrowForward, enabled = navigator.canGoNext)
            }
            Text(
                "View all steps",
                style = theme.captionStyle.copy(fontWeight = FontWeight.SemiBold, color = theme.secondaryTextColor, textAlign = androidx.compose.ui.text.style.TextAlign.Center),
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(role = Role.Button) { context.presentSheet(payload.title) { AllStepsList(payload.steps) } }
                    .padding(vertical = 4.dp),
            )
        }
    }
}

/** Every step in order, for the "View all steps" sheet. */
@Composable
internal fun AllStepsList(steps: List<StepCardPayload.Step>) {
    val theme = LocalChatTheme.current
    val shape = RoundedCornerShape(theme.capabilityCardRadius)
    Column(Modifier.fillMaxWidth().clip(shape).background(theme.cardFillColor).border(1.dp, theme.hairlineColor, shape)) {
        steps.forEachIndexed { index, step ->
            if (index > 0) CardHairline(Modifier.padding(start = 52.dp))
            Row(Modifier.fillMaxWidth().padding(14.dp).semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                NumberBadge(index + 1, 26)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(step.title, style = theme.bodyStyle.copy(fontWeight = FontWeight.SemiBold))
                    Text(step.detail, style = theme.bodyStyle(size = 15.0).copy(color = theme.secondaryTextColor))
                }
            }
        }
    }
}

/** A web source: optional image, site badge, title, and snippet. Long-press for Copy link and Share. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
public fun LinkPreviewCardView(payload: LinkPreviewPayload, context: CapabilityViewContext) {
    val theme = LocalChatTheme.current
    val androidContext = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    Box {
        Box(
            Modifier
                .combinedClickable(
                    role = Role.Button,
                    onClickLabel = "Open the page",
                    onLongClickLabel = "More options",
                    onLongClick = { menu = true },
                    onClick = { OpenChatLinks.open(androidContext, payload.url) },
                ),
        ) {
            CapabilityCard(padding = 0.dp) {
                if (payload.imageUrl != null) {
                    CapabilityRemoteImage(payload.imageUrl, Modifier.fillMaxWidth().height(140.dp))
                }
                Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        FaviconBadge(payload.url)
                        Text(
                            payload.siteName ?: CardText.domain(payload.url),
                            style = theme.captionStyle.copy(fontWeight = FontWeight.SemiBold, color = theme.secondaryTextColor),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Text(payload.title, style = theme.bodyStyle.copy(fontWeight = FontWeight.SemiBold), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    payload.snippet?.takeIf { it.isNotEmpty() }?.let {
                        Text(it, style = theme.bodyStyle(size = 15.0).copy(color = theme.secondaryTextColor), maxLines = 3, overflow = TextOverflow.Ellipsis)
                    }
                    Text(
                        CardText.domain(payload.url),
                        style = theme.captionStyle.copy(color = theme.mutedTextColor),
                        maxLines = 1,
                        modifier = Modifier.clearAndSetSemantics { },
                    )
                }
            }
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, modifier = Modifier.background(theme.elevatedSurfaceColor)) {
            DropdownMenuItem(
                text = { Text("Copy link", style = theme.bodyStyle) },
                leadingIcon = { Icon(Icons.Outlined.Link, contentDescription = null, tint = theme.primaryTextColor) },
                onClick = {
                    menu = false
                    context.copyToClipboard(payload.url)
                },
            )
            DropdownMenuItem(
                text = { Text("Share", style = theme.bodyStyle) },
                leadingIcon = { Icon(Icons.Outlined.Share, contentDescription = null, tint = theme.primaryTextColor) },
                onClick = {
                    menu = false
                    context.share(CapabilityShareItem.Url(payload.url))
                },
            )
        }
    }
}
