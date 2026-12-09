package dev.openchatui.cards

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.NearMe
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.openchatui.models.WeatherPayload
import dev.openchatui.ui.foundation.CapabilityCard
import dev.openchatui.ui.foundation.CapabilityViewContext
import dev.openchatui.ui.foundation.LocalChatTheme
import dev.openchatui.ui.foundation.bodyStyle
import dev.openchatui.ui.foundation.captionStyle
import dev.openchatui.ui.foundation.color
import dev.openchatui.ui.foundation.primaryTextColor
import dev.openchatui.ui.foundation.secondaryTextColor
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle as JavaTextStyle
import java.util.Locale
import kotlin.math.roundToInt

/** Current conditions over a sky gradient, with hourly and daily forecasts. */
@Composable
public fun WeatherCardView(payload: WeatherPayload, @Suppress("UNUSED_PARAMETER") context: CapabilityViewContext) {
    val theme = LocalChatTheme.current
    val sky = WeatherSky.from(payload.current.symbolName)
    val stops = sky.gradient(theme)
    val zone = ZoneId.systemDefault()
    val locale = Locale.getDefault()
    CapabilityCard(padding = 0.dp) {
        Column(
            Modifier
                .fillMaxWidth()
                .background(Brush.verticalGradient(listOf(stops.top.color, stops.bottom.color)))
                .padding(18.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            CurrentConditions(payload)
            if (payload.hourly.isNotEmpty()) {
                CardHairline()
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                    val hourFormat = DateTimeFormatter.ofPattern("h a", locale).withZone(zone)
                    payload.hourly.forEachIndexed { index, hour ->
                        val label = if (index == 0) "Now" else hourFormat.format(hour.date)
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                            modifier = Modifier.clearAndSetSemantics {
                                contentDescription = "$label, ${WeatherText.temperature(hour.temperature)}"
                            },
                        ) {
                            Text(label, style = theme.captionStyle.copy(fontWeight = FontWeight.SemiBold, color = theme.secondaryTextColor))
                            Box(Modifier.height(22.dp), contentAlignment = Alignment.Center) {
                                Icon(weatherIcon(hour.symbolName), contentDescription = null, tint = weatherIconTint(hour.symbolName), modifier = Modifier.size(20.dp))
                            }
                            Text(WeatherText.temperature(hour.temperature), style = theme.bodyStyle(size = 15.0, weight = FontWeight.Medium))
                        }
                    }
                }
            }
            if (payload.daily.isNotEmpty()) {
                CardHairline()
                DailyForecast(payload.daily, zone, locale)
            }
            payload.attribution?.takeIf { it.isNotEmpty() }?.let {
                Text(it, style = theme.captionStyle.copy(color = theme.secondaryTextColor))
            }
        }
    }
}

@Composable
private fun CurrentConditions(payload: WeatherPayload) {
    val theme = LocalChatTheme.current
    val current = payload.current
    Row(
        Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Icon(Icons.Filled.NearMe, contentDescription = null, tint = theme.primaryTextColor, modifier = Modifier.size(12.dp))
                Text(payload.locationName, style = theme.bodyStyle.copy(fontWeight = FontWeight.SemiBold), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text(
                WeatherText.temperature(current.temperature),
                style = theme.bodyStyle(size = 56.0, weight = FontWeight.Light),
                modifier = Modifier.semantics {
                    contentDescription = if (current.temperature.isFinite()) "${current.temperature.roundToInt()} degrees" else "Temperature unavailable"
                },
            )
            Text(current.condition, style = theme.bodyStyle)
            WeatherText.highLow(current)?.let { Text(it, style = theme.captionStyle.copy(color = theme.secondaryTextColor)) }
        }
        Icon(weatherIcon(current.symbolName), contentDescription = null, tint = weatherIconTint(current.symbolName), modifier = Modifier.size(44.dp))
    }
}

/** One row per day: weekday, icon, rain chance, and a low-to-high range bar scaled across the week. */
@Composable
private fun DailyForecast(days: List<WeatherPayload.Day>, zone: ZoneId, locale: Locale) {
    val theme = LocalChatTheme.current
    val weekLow = days.minOf { it.low }
    val weekHigh = days.maxOf { it.high }
    val span = (weekHigh - weekLow).takeIf { it > 0 } ?: 1.0
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        days.forEachIndexed { index, day ->
            val name = if (index == 0) "Today" else day.date.atZone(zone).dayOfWeek.getDisplayName(JavaTextStyle.SHORT, locale)
            Row(
                Modifier.fillMaxWidth().clearAndSetSemantics {
                    contentDescription = "$name, high ${WeatherText.temperature(day.high)}, low ${WeatherText.temperature(day.low)}"
                },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(name, style = theme.bodyStyle(size = 15.0, weight = FontWeight.Medium), modifier = Modifier.width(52.dp))
                Icon(weatherIcon(day.symbolName), contentDescription = null, tint = weatherIconTint(day.symbolName), modifier = Modifier.size(18.dp))
                Text(
                    day.precipitationChance?.takeIf { it >= 0.1 }?.let { "${(it * 100).roundToInt()}%" } ?: "",
                    style = theme.captionStyle.copy(color = theme.secondaryTextColor),
                    modifier = Modifier.width(36.dp),
                )
                Text(WeatherText.temperature(day.low), style = theme.bodyStyle(size = 15.0).copy(color = theme.secondaryTextColor))
                Box(Modifier.weight(1f).height(4.dp).clip(RoundedCornerShape(2.dp)).background(theme.primaryTextColor.copy(alpha = 0.15f))) {
                    val start = ((day.low - weekLow) / span).toFloat().coerceIn(0f, 1f)
                    val end = ((day.high - weekLow) / span).toFloat().coerceIn(start, 1f)
                    Row(Modifier.fillMaxWidth()) {
                        if (start > 0f) Box(Modifier.weight(start).height(4.dp))
                        Box(
                            Modifier
                                .weight((end - start).coerceAtLeast(0.02f))
                                .height(4.dp)
                                .clip(RoundedCornerShape(2.dp))
                                .background(Brush.horizontalGradient(listOf(theme.primaryTextColor.copy(alpha = 0.55f), theme.primaryTextColor))),
                        )
                        if (end < 1f) Box(Modifier.weight(1f - end).height(4.dp))
                    }
                }
                Text(WeatherText.temperature(day.high), style = theme.bodyStyle(size = 15.0, weight = FontWeight.Medium))
            }
        }
    }
}
