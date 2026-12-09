package dev.openchatui.harness

import android.content.Context
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import dev.openchatui.transports.ChatAuth
import dev.openchatui.transports.WireFormat
import dev.openchatui.ui.foundation.LocalChatTheme
import dev.openchatui.ui.foundation.OpenChatSheet
import dev.openchatui.ui.foundation.RuntimePermissionRequester
import dev.openchatui.ui.foundation.SegmentedPicker
import dev.openchatui.ui.foundation.SelectionCheckmark
import dev.openchatui.ui.foundation.SheetDivider
import dev.openchatui.ui.foundation.SheetPrimaryButton
import dev.openchatui.ui.foundation.SheetRow
import dev.openchatui.ui.foundation.SheetScaffold
import dev.openchatui.ui.foundation.SheetSection
import dev.openchatui.ui.foundation.accentColor
import dev.openchatui.ui.foundation.bodyStyle
import dev.openchatui.ui.foundation.captionStyle
import dev.openchatui.ui.foundation.elevatedSurfaceColor
import dev.openchatui.ui.foundation.mutedTextColor
import dev.openchatui.ui.foundation.primaryTextColor
import dev.openchatui.ui.foundation.secondaryTextColor
import dev.openchatui.voice.AndroidSpeechToTextProvider
import dev.openchatui.voice.AndroidTextToSpeechProvider
import dev.openchatui.voice.AudioConfiguration
import dev.openchatui.voice.CartesiaTextToSpeechProvider
import dev.openchatui.voice.DeepgramSpeechToTextProvider
import dev.openchatui.voice.ElevenLabsSpeechToTextProvider
import dev.openchatui.voice.ElevenLabsTextToSpeechProvider
import dev.openchatui.voice.GroqSpeechToTextProvider
import dev.openchatui.voice.GroqTextToSpeechProvider
import dev.openchatui.voice.OpenAiSpeechToTextProvider
import dev.openchatui.voice.OpenAiTextToSpeechProvider
import dev.openchatui.voice.SpeechToTextProvider
import dev.openchatui.voice.TextToSpeechProvider

/** The Live settings sheet on its own, as opened by `--es scenario live`. */
@Composable
fun LiveSettingsSheet(model: HarnessModel, onDismiss: () -> Unit) {
    OpenChatSheet(onDismiss = onDismiss, fullHeight = true) {
        LiveSettingsContent(model, isPushed = false, onClose = onDismiss, onFinished = onDismiss)
    }
}

/**
 * Picks a real chat endpoint plus independent speech-to-text and Read Aloud providers.
 *
 * Keys live only in this composable's state and the connection built from it. The form uses
 * `remember`, not `rememberSaveable`, so keys never reach saved instance state.
 */
@Composable
fun LiveSettingsContent(model: HarnessModel, isPushed: Boolean, onClose: () -> Unit, onFinished: () -> Unit) {
    val context = LocalContext.current.applicationContext
    val theme = LocalChatTheme.current
    var form by remember { mutableStateOf(LiveSettingsForm()) }
    val missingField = form.missingField

    SheetScaffold(title = "Live endpoint", onClose = onClose, isPushed = isPushed) {
        SheetSection(title = "Chat") {
            PickerRow("Provider", LiveProvider.entries, form.provider, LiveProvider::title) { form = form.withProvider(it) }
            if (form.provider == LiveProvider.CustomProxy) {
                SheetDivider()
                FieldRow(form.customBaseUrl, { form = form.copy(customBaseUrl = it) }, "Base URL, for example https://example.com/v1", KeyboardType.Uri)
                SheetDivider()
                Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp)) {
                    Text("Format", style = theme.captionStyle.copy(color = theme.secondaryTextColor), modifier = Modifier.padding(bottom = 8.dp))
                    SegmentedPicker(
                        options = listOf(WireFormat.OpenResponses, WireFormat.ChatCompletions, WireFormat.Auto),
                        selected = form.wireFormat,
                        label = { format ->
                            when (format) {
                                WireFormat.OpenResponses -> "Open Responses"
                                WireFormat.ChatCompletions -> "Chat Completions"
                                WireFormat.Auto -> "Auto"
                            }
                        },
                        onSelect = { form = form.copy(wireFormat = it) },
                    )
                }
            }
            SheetDivider()
            FieldRow(form.apiKey, { form = form.copy(apiKey = it) }, if (form.provider.requiresKey) "API key" else "API key (optional)", isSecret = true)
            SheetDivider()
            FieldRow(form.modelId, { form = form.copy(modelId = it) }, "Model")
        }

        SheetSection(title = "Dictation", footer = "Android speech recognition doesn't need a key.") {
            PickerRow("Speech to text", SpeechToTextChoice.entries, form.speechToText, SpeechToTextChoice::title) { form = form.copy(speechToText = it) }
            if (form.speechToText.needsKey) {
                SheetDivider()
                FieldRow(form.speechToTextKey, { form = form.copy(speechToTextKey = it) }, "${form.speechToText.title} API key", isSecret = true)
            }
        }

        SheetSection(title = "Read Aloud", footer = "Dictation and Read Aloud use separate providers and keys, so you can mix them.") {
            PickerRow("Read Aloud", ReadAloudChoice.entries, form.readAloud, ReadAloudChoice::title) { form = form.copy(readAloud = it) }
            if (form.readAloud.needsKey) {
                SheetDivider()
                FieldRow(form.readAloudKey, { form = form.copy(readAloudKey = it) }, "${form.readAloud.title} API key", isSecret = true)
            }
            if (form.readAloud.needsVoiceId) {
                SheetDivider()
                FieldRow(form.readAloudVoiceId, { form = form.copy(readAloudVoiceId = it) }, "Voice ID")
            }
        }

        Column {
            SheetPrimaryButton(
                title = "Connect",
                enabled = missingField == null,
                onClick = {
                    val endpoint = form.makeEndpoint() ?: return@SheetPrimaryButton
                    val audio = AudioConfiguration(makeSpeechToText(form, context, model.permissions), makeReadAloud(form, context))
                    model.connect(LiveConnection(endpoint, audio, form.summary(endpoint)))
                    onFinished()
                },
            )
            if (missingField != null) {
                Text(
                    missingField,
                    style = theme.captionStyle.copy(color = theme.secondaryTextColor),
                    modifier = Modifier.padding(start = 4.dp, top = 8.dp),
                )
            }
        }

        SheetSection(footer = "Keys stay in memory while the app is open. They aren't saved or logged.") {
            SheetRow(
                title = "Use sample data",
                onClick = {
                    model.useSampleData()
                    onFinished()
                },
            )
        }
    }
}

/** A row that shows the current choice and opens a menu of the others. */
@Composable
private fun <T> PickerRow(label: String, options: List<T>, selected: T, title: (T) -> String, onSelect: (T) -> Unit) {
    val theme = LocalChatTheme.current
    var isOpen by remember { mutableStateOf(false) }
    SheetRow(title = label, onClick = { isOpen = true }) {
        Box {
            Text(title(selected), style = theme.bodyStyle.copy(color = theme.mutedTextColor))
            DropdownMenu(expanded = isOpen, onDismissRequest = { isOpen = false }, containerColor = theme.elevatedSurfaceColor) {
                for (option in options) {
                    DropdownMenuItem(
                        text = { Text(title(option), style = theme.bodyStyle.copy(color = theme.primaryTextColor)) },
                        trailingIcon = { SelectionCheckmark(option == selected) },
                        onClick = {
                            isOpen = false
                            onSelect(option)
                        },
                    )
                }
            }
        }
    }
}

/** A single-line text field row. Secret fields hide their text and turn off suggestions. */
@Composable
private fun FieldRow(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    keyboardType: KeyboardType = KeyboardType.Text,
    isSecret: Boolean = false,
) {
    val theme = LocalChatTheme.current
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        BasicTextField(
            value = value,
            onValueChange = onValueChange,
            modifier = Modifier.fillMaxWidth(),
            textStyle = theme.bodyStyle.copy(color = theme.primaryTextColor),
            cursorBrush = SolidColor(theme.accentColor),
            singleLine = true,
            visualTransformation = if (isSecret) PasswordVisualTransformation() else VisualTransformation.None,
            keyboardOptions = KeyboardOptions(
                capitalization = KeyboardCapitalization.None,
                autoCorrectEnabled = false,
                keyboardType = if (isSecret) KeyboardType.Password else keyboardType,
            ),
            decorationBox = { inner ->
                Box {
                    if (value.isEmpty()) Text(placeholder, style = theme.bodyStyle.copy(color = theme.mutedTextColor))
                    inner()
                }
            },
        )
    }
}

private fun makeSpeechToText(form: LiveSettingsForm, context: Context, permissions: RuntimePermissionRequester): SpeechToTextProvider {
    val auth = ChatAuth.ApiKey(form.speechToTextKey.trim())
    return when (form.speechToText) {
        SpeechToTextChoice.Device -> AndroidSpeechToTextProvider(context, permissions)
        SpeechToTextChoice.ElevenLabs -> ElevenLabsSpeechToTextProvider(auth)
        SpeechToTextChoice.Groq -> GroqSpeechToTextProvider(auth)
        SpeechToTextChoice.OpenAi -> OpenAiSpeechToTextProvider(auth)
        SpeechToTextChoice.Deepgram -> DeepgramSpeechToTextProvider(auth)
    }
}

private fun makeReadAloud(form: LiveSettingsForm, context: Context): TextToSpeechProvider {
    val auth = ChatAuth.ApiKey(form.readAloudKey.trim())
    val voiceId = form.readAloudVoiceId.trim()
    return when (form.readAloud) {
        ReadAloudChoice.Device -> AndroidTextToSpeechProvider(context)
        ReadAloudChoice.ElevenLabs -> ElevenLabsTextToSpeechProvider(auth, voiceId)
        ReadAloudChoice.Groq -> GroqTextToSpeechProvider(auth)
        ReadAloudChoice.OpenAi -> OpenAiTextToSpeechProvider(auth)
        ReadAloudChoice.Cartesia -> CartesiaTextToSpeechProvider(auth, voiceId)
    }
}
