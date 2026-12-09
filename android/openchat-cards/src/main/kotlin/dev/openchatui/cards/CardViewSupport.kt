package dev.openchatui.cards

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AcUnit
import androidx.compose.material.icons.outlined.Cloud
import androidx.compose.material.icons.outlined.Dehaze
import androidx.compose.material.icons.outlined.FilterDrama
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.NightsStay
import androidx.compose.material.icons.outlined.Thunderstorm
import androidx.compose.material.icons.outlined.Umbrella
import androidx.compose.material.icons.outlined.WbSunny
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.openchatui.ui.foundation.CapabilityRemoteImage
import dev.openchatui.ui.foundation.LocalChatTheme
import dev.openchatui.ui.foundation.capabilityCardRadius
import dev.openchatui.ui.foundation.captionStyle
import dev.openchatui.ui.foundation.cardFillColor
import dev.openchatui.ui.foundation.hairlineColor
import dev.openchatui.ui.foundation.mutedTextColor
import dev.openchatui.ui.foundation.primaryTextColor

/** Small caption label used above fields inside cards. */
@Composable
internal fun CardFieldLabel(text: String) {
    val theme = LocalChatTheme.current
    Text(text, style = theme.captionStyle.copy(fontWeight = FontWeight.SemiBold, color = theme.mutedTextColor))
}

/** 1dp divider inside cards. */
@Composable
internal fun CardHairline(modifier: Modifier = Modifier) {
    Spacer(modifier.fillMaxWidth().height(1.dp).background(LocalChatTheme.current.hairlineColor))
}

/** A grouped section with a caption title and a bordered body, used in card detail sheets. */
@Composable
internal fun CardSection(title: String, content: @Composable ColumnScope.() -> Unit) {
    val theme = LocalChatTheme.current
    val shape = RoundedCornerShape(theme.capabilityCardRadius)
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            title,
            style = theme.captionStyle.copy(fontWeight = FontWeight.SemiBold),
            modifier = Modifier.padding(horizontal = 4.dp),
        )
        Column(
            Modifier.fillMaxWidth().clip(shape).background(theme.cardFillColor).border(1.dp, theme.hairlineColor, shape),
            content = content,
        )
    }
}

/** A site icon with a globe fallback, sized for a badge. */
@Composable
internal fun FaviconBadge(url: String, size: Dp = 16.dp) {
    val theme = LocalChatTheme.current
    val favicon = CardText.faviconUrl(url)
    if (favicon != null) {
        CapabilityRemoteImage(
            favicon,
            Modifier.size(size).clip(RoundedCornerShape(4.dp)),
            placeholderIcon = Icons.Outlined.Language,
            maxEdgePx = 64,
        )
    } else {
        Icon(Icons.Outlined.Language, contentDescription = null, tint = theme.mutedTextColor, modifier = Modifier.size(size))
    }
}

/** A Material icon for a weather symbol name (iOS payloads use SF Symbol names). */
internal fun weatherIcon(symbolName: String): ImageVector {
    val name = symbolName.lowercase()
    return when (WeatherSky.from(symbolName)) {
        WeatherSky.Storm -> Icons.Outlined.Thunderstorm
        WeatherSky.Snow -> Icons.Outlined.AcUnit
        WeatherSky.Rain -> Icons.Outlined.Umbrella
        WeatherSky.Fog -> Icons.Outlined.Dehaze
        WeatherSky.Night -> Icons.Outlined.NightsStay
        WeatherSky.PartlyCloudy -> Icons.Outlined.FilterDrama
        WeatherSky.Clear -> Icons.Outlined.WbSunny
        WeatherSky.Cloudy -> if ("sun" in name) Icons.Outlined.FilterDrama else Icons.Outlined.Cloud
    }
}

/** Tint for a weather icon: warm for sun, cool for precipitation, the text color otherwise. */
@Composable
internal fun weatherIconTint(symbolName: String): Color {
    val theme = LocalChatTheme.current
    return when (WeatherSky.from(symbolName)) {
        WeatherSky.Clear, WeatherSky.PartlyCloudy -> Color(0xFFFFC53D)
        WeatherSky.Rain, WeatherSky.Storm -> Color(0xFF7FB2FF)
        WeatherSky.Snow -> Color(0xFFDCEBFF)
        else -> theme.primaryTextColor
    }
}
