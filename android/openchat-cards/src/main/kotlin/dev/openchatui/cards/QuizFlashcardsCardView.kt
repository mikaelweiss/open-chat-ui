package dev.openchatui.cards

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.outlined.Lightbulb
import androidx.compose.material.icons.outlined.RestartAlt
import androidx.compose.material.icons.outlined.School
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import dev.openchatui.models.QuizPayload
import dev.openchatui.ui.foundation.CapabilityCard
import dev.openchatui.ui.foundation.CapabilityCardHeader
import dev.openchatui.ui.foundation.CapabilityPillButton
import dev.openchatui.ui.foundation.CapabilityPillStyle
import dev.openchatui.ui.foundation.CapabilityViewContext
import dev.openchatui.ui.foundation.LocalChatTheme
import dev.openchatui.ui.foundation.SegmentedPicker
import dev.openchatui.ui.foundation.bodyStyle
import dev.openchatui.ui.foundation.captionStyle
import dev.openchatui.ui.foundation.cardInsetColor
import dev.openchatui.ui.foundation.destructiveColor
import dev.openchatui.ui.foundation.hairlineColor
import dev.openchatui.ui.foundation.mutedTextColor
import dev.openchatui.ui.foundation.primaryTextColor
import dev.openchatui.ui.foundation.secondaryTextColor
import dev.openchatui.ui.foundation.successColor

/** Quiz and flashcards in one card, with a segmented toggle when both are present. Progress persists per card. */
@Composable
public fun QuizFlashcardsCardView(payload: QuizPayload, artifactId: String, context: CapabilityViewContext) {
    val stateKey = "$artifactId.quiz"
    var mode by remember(payload) {
        mutableStateOf(
            when {
                payload.questions.isEmpty() -> QuizPayload.Mode.Flashcards
                payload.flashcards.isEmpty() -> QuizPayload.Mode.Quiz
                else -> payload.defaultMode
            },
        )
    }
    var progress by remember(payload, stateKey) { mutableStateOf(QuizProgress.restore(payload.questions, context.loadCardState(stateKey))) }
    val update: (QuizProgress) -> Unit = { next ->
        progress = next
        context.persistCardState(next.jsonValue, stateKey)
    }
    CapabilityCard {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            CapabilityCardHeader(title = payload.title, icon = Icons.Outlined.School)
            if (payload.questions.isNotEmpty() && payload.flashcards.isNotEmpty()) {
                SegmentedPicker(
                    listOf(QuizPayload.Mode.Quiz, QuizPayload.Mode.Flashcards),
                    mode,
                    { if (it == QuizPayload.Mode.Quiz) "Quiz" else "Flashcards" },
                    { mode = it },
                )
            }
            when (mode) {
                QuizPayload.Mode.Quiz -> {
                    val question = progress.current
                    if (progress.isShowingResults) {
                        QuizResults(progress) { update(progress.reset()) }
                    } else if (question != null) {
                        QuestionView(progress, question, update)
                    }
                }
                QuizPayload.Mode.Flashcards -> FlashcardDeckView(payload.flashcards)
            }
        }
    }
}

@Composable
private fun QuestionView(progress: QuizProgress, question: QuizPayload.Question, update: (QuizProgress) -> Unit) {
    val theme = LocalChatTheme.current
    val selection = progress.selection(question)
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(progress.positionText, style = theme.captionStyle.copy(fontWeight = FontWeight.SemiBold, color = theme.mutedTextColor))
        Text(question.prompt, style = theme.bodyStyle.copy(fontWeight = FontWeight.SemiBold))
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            question.choices.forEachIndexed { index, choice ->
                ChoiceRow(question, index, choice, selection) { update(progress.select(index)) }
            }
        }
        val hint = question.hint
        if (selection != null) {
            val isCorrect = question.isCorrect(selection)
            Column(Modifier.semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    val color = if (isCorrect) theme.successColor else theme.destructiveColor
                    Icon(if (isCorrect) Icons.Filled.CheckCircle else Icons.Filled.Cancel, contentDescription = null, tint = color, modifier = Modifier.size(18.dp))
                    Text(if (isCorrect) "Correct" else "Incorrect", style = theme.bodyStyle(size = 15.0, weight = FontWeight.SemiBold).copy(color = color))
                }
                question.explanation?.takeIf { it.isNotEmpty() }?.let {
                    Text(it, style = theme.captionStyle.copy(color = theme.secondaryTextColor))
                }
            }
        } else if (!hint.isNullOrEmpty()) {
            val revealed = progress.isHintRevealed(question)
            Row(
                Modifier.then(if (revealed) Modifier else Modifier.clickable(role = Role.Button) { update(progress.revealHint()) }),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Icon(Icons.Outlined.Lightbulb, contentDescription = null, tint = theme.secondaryTextColor, modifier = Modifier.size(16.dp))
                Text(
                    if (revealed) hint else "Show hint",
                    style = theme.captionStyle.copy(
                        fontWeight = if (revealed) FontWeight.Normal else FontWeight.SemiBold,
                        color = theme.secondaryTextColor,
                    ),
                )
            }
        }
        Row(Modifier.fillMaxWidth()) {
            Spacer(Modifier.weight(1f))
            if (progress.isLast) {
                CapabilityPillButton("View results", onClick = { update(progress.showResults()) }, enabled = selection != null)
            } else {
                CapabilityPillButton(
                    "Next",
                    onClick = { update(progress.goNext()) },
                    icon = Icons.AutoMirrored.Filled.ArrowForward,
                    enabled = selection != null,
                )
            }
        }
    }
}

@Composable
private fun ChoiceRow(question: QuizPayload.Question, index: Int, choice: String, selection: Int?, onSelect: () -> Unit) {
    val theme = LocalChatTheme.current
    val isAnswered = selection != null
    val isCorrectChoice = index == question.correctIndex
    val isSelected = selection == index
    val highlight: Color? = when {
        !isAnswered -> null
        isCorrectChoice -> theme.successColor
        isSelected -> theme.destructiveColor
        else -> null
    }
    val shape = RoundedCornerShape(12.dp)
    Row(
        Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(highlight?.copy(alpha = 0.16f) ?: theme.cardInsetColor)
            .border(if (highlight == null) 1.dp else 1.5.dp, highlight ?: theme.hairlineColor, shape)
            .clickable(enabled = !isAnswered, role = Role.Button, onClick = onSelect)
            .semantics { selected = isSelected }
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(choice, style = theme.bodyStyle(size = 15.0), modifier = Modifier.weight(1f))
        if (isAnswered && isCorrectChoice) {
            Icon(Icons.Filled.CheckCircle, contentDescription = "Correct answer", tint = theme.successColor, modifier = Modifier.size(20.dp))
        } else if (isSelected) {
            Icon(Icons.Filled.Cancel, contentDescription = "Your answer", tint = theme.destructiveColor, modifier = Modifier.size(20.dp))
        }
    }
}

@Composable
private fun QuizResults(progress: QuizProgress, onReset: () -> Unit) {
    val theme = LocalChatTheme.current
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Text("${progress.percentCorrect}%", style = theme.bodyStyle(size = 44.0, weight = FontWeight.Bold))
        Text(
            "You got ${progress.correctCount} of ${progress.questions.size} right.",
            style = theme.bodyStyle(size = 15.0).copy(color = theme.secondaryTextColor),
        )
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Stat("Correct", progress.correctCount, theme.successColor, Modifier.weight(1f))
            Stat("Incorrect", progress.incorrectCount, theme.destructiveColor, Modifier.weight(1f))
        }
        CapabilityPillButton("Try again", onClick = onReset, icon = Icons.Outlined.RestartAlt, style = CapabilityPillStyle.Outline)
    }
}

@Composable
private fun Stat(title: String, value: Int, color: Color, modifier: Modifier) {
    val theme = LocalChatTheme.current
    Column(
        modifier.clip(RoundedCornerShape(12.dp)).background(theme.cardInsetColor).padding(vertical = 12.dp).semantics(mergeDescendants = true) {},
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text("$value", style = theme.bodyStyle(size = 22.0, weight = FontWeight.SemiBold).copy(color = color))
        Text(title, style = theme.captionStyle.copy(color = theme.secondaryTextColor))
    }
}

/** Flip cards with Back and Next. */
@Composable
private fun FlashcardDeckView(cards: List<QuizPayload.Flashcard>) {
    val theme = LocalChatTheme.current
    var navigator by remember(cards) { mutableStateOf(StepNavigator(cards.size)) }
    var isFlipped by remember { mutableStateOf(false) }
    val rotation by animateFloatAsState(if (isFlipped) 180f else 0f, tween(450), label = "flip")
    val card = cards.getOrNull(navigator.index) ?: return
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Card ${navigator.index + 1} of ${cards.size}", style = theme.captionStyle.copy(fontWeight = FontWeight.SemiBold, color = theme.mutedTextColor))
        val showingBack = rotation > 90f
        Box(
            Modifier
                .fillMaxWidth()
                .graphicsLayer {
                    rotationY = rotation
                    cameraDistance = 12f * density
                }
                .clickable(role = Role.Button, onClickLabel = "Flip the card") { isFlipped = !isFlipped }
                .clearAndSetSemantics {
                    contentDescription = if (isFlipped) card.back else card.front
                    onClick("Flip the card") {
                        isFlipped = !isFlipped
                        true
                    }
                },
        ) {
            // The back face is pre-rotated so its text reads correctly once the card turns over.
            Box(Modifier.graphicsLayer { rotationY = if (showingBack) 180f else 0f }) {
                FlashcardFace(if (showingBack) card.back else card.front, if (showingBack) "Back" else "Front")
            }
        }
        Text("Tap the card to flip it.", style = theme.captionStyle.copy(color = theme.mutedTextColor), textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
        Row(Modifier.fillMaxWidth()) {
            CapabilityPillButton(
                "Back",
                onClick = {
                    isFlipped = false
                    navigator = navigator.back()
                },
                icon = Icons.AutoMirrored.Filled.ArrowBack,
                style = CapabilityPillStyle.Outline,
                enabled = navigator.canGoBack,
            )
            Spacer(Modifier.weight(1f))
            CapabilityPillButton(
                "Next",
                onClick = {
                    isFlipped = false
                    navigator = navigator.next()
                },
                icon = Icons.AutoMirrored.Filled.ArrowForward,
                enabled = navigator.canGoNext,
            )
        }
    }
}

@Composable
private fun FlashcardFace(text: String, label: String) {
    val theme = LocalChatTheme.current
    val shape = RoundedCornerShape(16.dp)
    Column(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 150.dp)
            .clip(shape)
            .background(theme.cardInsetColor)
            .border(1.dp, theme.hairlineColor, shape)
            .padding(20.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterVertically),
    ) {
        Text(label, style = theme.captionStyle.copy(fontWeight = FontWeight.SemiBold, color = theme.mutedTextColor))
        Text(text, style = theme.bodyStyle(size = 20.0, weight = FontWeight.SemiBold).copy(color = theme.primaryTextColor), textAlign = TextAlign.Center)
    }
}
