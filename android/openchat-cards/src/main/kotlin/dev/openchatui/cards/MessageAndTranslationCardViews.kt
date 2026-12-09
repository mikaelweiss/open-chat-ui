package dev.openchatui.cards

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.background
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Email
import androidx.compose.material.icons.outlined.Sms
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.openchatui.models.MessageDraftPayload
import dev.openchatui.models.TranslationPayload
import dev.openchatui.ui.foundation.CapabilityCard
import dev.openchatui.ui.foundation.CapabilityPillButton
import dev.openchatui.ui.foundation.CapabilityPillStyle
import dev.openchatui.ui.foundation.CapabilityShareItem
import dev.openchatui.ui.foundation.CapabilityViewContext
import dev.openchatui.ui.foundation.LocalCapabilityViewRegistry
import dev.openchatui.ui.foundation.LocalChatTheme
import dev.openchatui.ui.foundation.OpenChatLinks
import dev.openchatui.ui.foundation.bodyStyle
import dev.openchatui.ui.foundation.captionStyle
import dev.openchatui.ui.foundation.cardInsetColor
import dev.openchatui.ui.foundation.mutedTextColor
import dev.openchatui.ui.foundation.secondaryTextColor
import kotlinx.coroutines.launch

/** An email or text message draft with Copy and Send. Nothing is sent until the person sends it themselves. */
@Composable
public fun MessageDraftCardView(payload: MessageDraftPayload, context: CapabilityViewContext) {
    val theme = LocalChatTheme.current
    val androidContext = LocalContext.current
    val isEmail = payload.channel == MessageDraftPayload.Channel.Email
    var isExpanded by remember { mutableStateOf(false) }
    CapabilityCard {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(if (isEmail) Icons.Outlined.Email else Icons.Outlined.Sms, contentDescription = null, tint = theme.secondaryTextColor, modifier = Modifier.size(16.dp))
                Text(MessageDraftText.channelTitle(payload.channel), style = theme.bodyStyle.copy(fontWeight = FontWeight.SemiBold))
            }
            if (payload.recipients.isNotEmpty()) DraftField("To", payload.recipients.joinToString(", "))
            payload.approach?.takeIf { it.isNotEmpty() }?.let { DraftField("Approach", it) }
            if (isEmail) payload.subject?.takeIf { it.isNotEmpty() }?.let { DraftField("Subject", it) }
            Column(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(theme.cardInsetColor).padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                SelectionContainer {
                    Text(
                        payload.body,
                        style = theme.bodyStyle(size = 15.0),
                        maxLines = if (isExpanded) Int.MAX_VALUE else 6,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (payload.body.length > 280) {
                    Text(
                        if (isExpanded) "Show less" else "Show more",
                        style = theme.captionStyle.copy(fontWeight = FontWeight.SemiBold, color = theme.secondaryTextColor),
                        modifier = Modifier.clickable(role = Role.Button) { isExpanded = !isExpanded },
                    )
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Spacer(Modifier.weight(1f))
                CapabilityPillButton(
                    "Copy",
                    onClick = { context.copyToClipboard(MessageDraftText.shareText(payload)) },
                    icon = Icons.Outlined.ContentCopy,
                    style = CapabilityPillStyle.Outline,
                )
                CapabilityPillButton(
                    MessageDraftText.sendTitle(payload.channel),
                    onClick = {
                        // Opens the system composer with everything filled in; the person sends it from there.
                        val intent = Intent(Intent.ACTION_SENDTO, Uri.parse(MessageDraftText.composeUri(payload))).apply {
                            if (isEmail) {
                                putExtra(Intent.EXTRA_EMAIL, payload.recipients.toTypedArray())
                                payload.subject?.let { putExtra(Intent.EXTRA_SUBJECT, it) }
                                putExtra(Intent.EXTRA_TEXT, payload.body)
                            } else {
                                putExtra("sms_body", payload.body)
                            }
                        }
                        if (!OpenChatLinks.start(androidContext, intent)) {
                            // No mail or messaging app on this device: hand the text to the share sheet instead.
                            context.share(CapabilityShareItem.Text(MessageDraftText.shareText(payload)))
                        }
                    },
                    icon = Icons.AutoMirrored.Outlined.Send,
                )
            }
        }
    }
}

@Composable
private fun DraftField(label: String, value: String) {
    val theme = LocalChatTheme.current
    Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        CardFieldLabel(label)
        Text(value, style = theme.bodyStyle(size = 15.0))
    }
}

/** Original and translated text with Copy and Read Aloud. */
@Composable
public fun TranslationCardView(payload: TranslationPayload, artifactId: String, context: CapabilityViewContext) {
    val theme = LocalChatTheme.current
    val voice = LocalCapabilityViewRegistry.current?.voice
    val scope = rememberCoroutineScope()
    val speechId = "translation-$artifactId"
    CapabilityCard {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                CardFieldLabel(payload.sourceLanguage)
                SelectionContainer { Text(payload.sourceText, style = theme.bodyStyle.copy(color = theme.secondaryTextColor)) }
            }
            CardHairline()
            Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                CardFieldLabel(payload.targetLanguage)
                SelectionContainer {
                    Text(payload.translatedText, style = theme.bodyStyle(size = theme.typography.headlineSize, weight = FontWeight.SemiBold))
                }
                payload.pronunciation?.takeIf { it.isNotEmpty() }?.let {
                    Text(it, style = theme.bodyStyle(size = 15.0, italic = true).copy(color = theme.mutedTextColor))
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                CapabilityPillButton(
                    "Copy",
                    onClick = { context.copyToClipboard(payload.translatedText) },
                    icon = Icons.Outlined.ContentCopy,
                    style = CapabilityPillStyle.Outline,
                )
                if (voice != null) {
                    val isSpeaking = voice.isSpeaking && voice.speakingMessageId == speechId
                    CapabilityPillButton(
                        if (isSpeaking) "Stop" else "Read Aloud",
                        onClick = {
                            if (isSpeaking) voice.stopSpeaking() else scope.launch { voice.readAloud(payload.translatedText, speechId) }
                        },
                        icon = if (isSpeaking) Icons.Filled.Stop else Icons.AutoMirrored.Outlined.VolumeUp,
                        style = CapabilityPillStyle.Subtle,
                    )
                } else {
                    CapabilityPillButton(
                        "Read Aloud",
                        onClick = {},
                        icon = Icons.AutoMirrored.Outlined.VolumeUp,
                        style = CapabilityPillStyle.Subtle,
                        enabled = false,
                        modifier = Modifier.semantics { stateDescription = "Read Aloud isn't set up in this app." },
                    )
                }
            }
        }
    }
}
