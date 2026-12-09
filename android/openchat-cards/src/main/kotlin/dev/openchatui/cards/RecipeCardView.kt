package dev.openchatui.cards

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Restaurant
import androidx.compose.material.icons.outlined.RestartAlt
import androidx.compose.material.icons.outlined.ShoppingBasket
import androidx.compose.material.icons.outlined.Timer
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.openchatui.models.MeasurementSystem
import dev.openchatui.models.RecipePayload
import dev.openchatui.models.RecipeScaler
import dev.openchatui.models.get
import dev.openchatui.models.intValue
import dev.openchatui.models.stringValue
import dev.openchatui.ui.foundation.CapabilityCard
import dev.openchatui.ui.foundation.CapabilityPillButton
import dev.openchatui.ui.foundation.CapabilityPillStyle
import dev.openchatui.ui.foundation.CapabilityRemoteImage
import dev.openchatui.ui.foundation.CapabilityViewContext
import dev.openchatui.ui.foundation.LocalChatTheme
import dev.openchatui.ui.foundation.SegmentedPicker
import dev.openchatui.ui.foundation.bodyStyle
import dev.openchatui.ui.foundation.capabilityCardRadius
import dev.openchatui.ui.foundation.captionStyle
import dev.openchatui.ui.foundation.cardFillColor
import dev.openchatui.ui.foundation.cardInsetColor
import dev.openchatui.ui.foundation.hairlineColor
import dev.openchatui.ui.foundation.headlineStyle
import dev.openchatui.ui.foundation.mutedTextColor
import dev.openchatui.ui.foundation.primaryActionFill
import dev.openchatui.ui.foundation.primaryActionForeground
import dev.openchatui.ui.foundation.primaryTextColor
import dev.openchatui.ui.foundation.secondaryTextColor
import dev.openchatui.ui.foundation.successColor
import java.time.Instant
import kotlinx.coroutines.delay
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** Recipe preview: photo header, title, servings and step count, ingredients summary, and "Start cooking". */
@Composable
public fun RecipeCardView(payload: RecipePayload, artifactId: String, context: CapabilityViewContext) {
    val theme = LocalChatTheme.current
    CapabilityCard(padding = 0.dp) {
        if (payload.imageUrl != null) {
            CapabilityRemoteImage(payload.imageUrl, Modifier.fillMaxWidth().height(168.dp), placeholderIcon = Icons.Outlined.Restaurant)
        }
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(payload.title, style = theme.headlineStyle)
                Text(RecipeText.servingsAndSteps(payload), style = theme.captionStyle.copy(color = theme.secondaryTextColor))
            }
            payload.summary?.takeIf { it.isNotEmpty() }?.let {
                Text(it, style = theme.bodyStyle(size = 15.0).copy(color = theme.secondaryTextColor), maxLines = 3, overflow = TextOverflow.Ellipsis)
            }
            Row(
                Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(theme.cardInsetColor)
                    .padding(12.dp)
                    .semantics(mergeDescendants = true) {},
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(Icons.Outlined.ShoppingBasket, contentDescription = null, tint = theme.secondaryTextColor, modifier = Modifier.width(24.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(RecipeText.ingredientCount(payload), style = theme.bodyStyle(size = 15.0, weight = FontWeight.SemiBold))
                    Text(
                        RecipeText.ingredientPreview(payload),
                        style = theme.captionStyle.copy(color = theme.mutedTextColor),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            CapabilityPillButton(
                "Start cooking",
                onClick = { context.presentSheet(payload.title) { RecipeDetailSheet(payload, artifactId, context) } },
                icon = Icons.Outlined.Restaurant,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

/** The "Start cooking" sheet: servings stepper, US/Metric units, scaled ingredients, steps with timers, notes, and Copy. */
@Composable
public fun RecipeDetailSheet(recipe: RecipePayload, artifactId: String, context: CapabilityViewContext) {
    val theme = LocalChatTheme.current
    val stateKey = "$artifactId.recipe"
    // Restore once, before first composition, so saved servings never flash the default.
    val saved = remember(stateKey) { context.loadCardState(stateKey) }
    var servings by remember(stateKey) {
        mutableStateOf(saved?.get("servings")?.intValue?.coerceIn(RecipeScaler.MINIMUM_SERVINGS, RecipeScaler.MAXIMUM_SERVINGS) ?: recipe.servings)
    }
    var system by remember(stateKey) {
        mutableStateOf(
            MeasurementSystem.entries.firstOrNull { it.name.equals(saved?.get("system")?.stringValue, ignoreCase = true) }
                ?: RecipeText.preferredSystem(recipe),
        )
    }
    fun save() {
        context.persistCardState(
            JsonObject(mapOf("servings" to JsonPrimitive(servings), "system" to JsonPrimitive(system.name.lowercase()))),
            stateKey,
        )
    }
    val displayed = RecipeScaler.convert(RecipeScaler.scale(recipe, servings), system)
    val shape = RoundedCornerShape(theme.capabilityCardRadius)
    Column(verticalArrangement = Arrangement.spacedBy(22.dp)) {
        Column(
            Modifier.fillMaxWidth().clip(shape).background(theme.cardFillColor).border(1.dp, theme.hairlineColor, shape).padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Servings", style = theme.bodyStyle, modifier = Modifier.weight(1f))
                StepperButton(Icons.Filled.Remove, "Fewer servings", servings > RecipeScaler.MINIMUM_SERVINGS) {
                    servings -= 1
                    save()
                }
                Text(
                    "$servings",
                    style = theme.bodyStyle.copy(fontWeight = FontWeight.SemiBold),
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .widthIn(min = 42.dp)
                        .clearAndSetSemantics { contentDescription = CardText.count(servings, "serving", "servings") },
                )
                StepperButton(Icons.Filled.Add, "More servings", servings < RecipeScaler.MAXIMUM_SERVINGS) {
                    servings += 1
                    save()
                }
            }
            SegmentedPicker(MeasurementSystem.entries, system, { it.displayName }, {
                system = it
                save()
            })
        }
        CardSection("Ingredients") {
            displayed.ingredients.forEachIndexed { index, ingredient ->
                if (index > 0) CardHairline(Modifier.padding(start = 14.dp))
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 11.dp).semantics(mergeDescendants = true) {},
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(RecipeText.quantityText(ingredient), style = theme.bodyStyle(size = 15.0, weight = FontWeight.SemiBold), modifier = Modifier.width(84.dp))
                    Text(RecipeText.nameText(ingredient), style = theme.bodyStyle(size = 15.0), modifier = Modifier.weight(1f))
                }
            }
        }
        CardSection("Steps") {
            displayed.steps.forEachIndexed { index, step ->
                if (index > 0) CardHairline(Modifier.padding(start = 14.dp))
                Row(Modifier.fillMaxWidth().padding(14.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    NumberBadge(index + 1, 24)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text(step.text, style = theme.bodyStyle(size = 15.0))
                        val seconds = step.timerSeconds
                        if (seconds != null && seconds > 0) StepTimerView(seconds)
                    }
                }
            }
        }
        recipe.summary?.takeIf { it.isNotEmpty() }?.let { summary ->
            CardSection("Notes") {
                Text(summary, style = theme.bodyStyle, modifier = Modifier.fillMaxWidth().padding(14.dp))
            }
        }
        CapabilityPillButton(
            "Copy recipe",
            onClick = { context.copyToClipboard(RecipeText.plainText(displayed)) },
            icon = Icons.Outlined.ContentCopy,
            style = CapabilityPillStyle.Outline,
            modifier = Modifier.fillMaxWidth(),
        )
        Spacer(Modifier.height(8.dp))
    }
}

/** A filled circle with a step number, used by recipes and step guides. */
@Composable
internal fun NumberBadge(number: Int, diameter: Int) {
    val theme = LocalChatTheme.current
    Box(
        Modifier.size(diameter.dp).clip(CircleShape).background(theme.primaryActionFill).clearAndSetSemantics { contentDescription = "Step $number" },
        contentAlignment = Alignment.Center,
    ) {
        Text("$number", style = theme.captionStyle.copy(fontWeight = FontWeight.Bold, color = theme.primaryActionForeground))
    }
}

@Composable
private fun StepperButton(icon: ImageVector, label: String, enabled: Boolean, onClick: () -> Unit) {
    val theme = LocalChatTheme.current
    Box(
        Modifier
            .size(34.dp)
            .alpha(if (enabled) 1f else 0.4f)
            .clip(CircleShape)
            .background(theme.cardInsetColor)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = null, tint = theme.primaryTextColor, modifier = Modifier.size(16.dp))
    }
}

/** Countdown for a recipe step with Start, Pause, Resume, and Reset. Ticks once a second while running. */
@Composable
internal fun StepTimerView(durationSeconds: Int) {
    val theme = LocalChatTheme.current
    var timer by remember(durationSeconds) { mutableStateOf(CountdownTimer(durationSeconds.toDouble())) }
    var now by remember { mutableStateOf(Instant.now()) }
    LaunchedEffect(timer.isRunning) {
        while (timer.isRunning) {
            now = Instant.now()
            if (timer.isFinished(now)) {
                timer = timer.pause(now)
                break
            }
            delay(250)
        }
    }
    val isFinished = timer.isFinished(now)
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(theme.cardInsetColor).padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(
            if (isFinished) Icons.Filled.CheckCircle else Icons.Outlined.Timer,
            contentDescription = null,
            tint = if (isFinished) theme.successColor else theme.secondaryTextColor,
            modifier = Modifier.size(18.dp),
        )
        Text(
            if (isFinished) "Done" else CountdownFormatter.string(timer.remaining(now)),
            style = theme.bodyStyle(size = 15.0, weight = FontWeight.SemiBold),
            modifier = Modifier.weight(1f),
        )
        if (timer.hasProgress) {
            TimerButton("Reset", Icons.Outlined.RestartAlt) {
                timer = timer.reset()
                now = Instant.now()
            }
        }
        if (!isFinished) {
            if (timer.isRunning) {
                TimerButton("Pause", Icons.Filled.Pause) { timer = timer.pause(Instant.now()) }
            } else {
                TimerButton(if (timer.hasProgress) "Resume" else "Start", Icons.Filled.PlayArrow) {
                    now = Instant.now()
                    timer = timer.start(now)
                }
            }
        }
    }
}

@Composable
private fun TimerButton(title: String, icon: ImageVector, onClick: () -> Unit) {
    val theme = LocalChatTheme.current
    Row(
        Modifier
            .clip(CircleShape)
            .background(theme.cardFillColor)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Icon(icon, contentDescription = null, tint = theme.primaryTextColor, modifier = Modifier.size(14.dp))
        Text(title, style = theme.captionStyle.copy(fontWeight = FontWeight.SemiBold, color = theme.primaryTextColor))
    }
}
