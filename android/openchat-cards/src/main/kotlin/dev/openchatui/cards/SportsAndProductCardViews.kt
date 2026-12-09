package dev.openchatui.cards

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.automirrored.filled.StarHalf
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.StarBorder
import androidx.compose.material.icons.outlined.Shield
import androidx.compose.material.icons.outlined.ShoppingBag
import androidx.compose.material.icons.outlined.SportsSoccer
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.openchatui.models.ProductCardPayload
import dev.openchatui.models.SportsPayload
import dev.openchatui.ui.foundation.CapabilityCard
import dev.openchatui.ui.foundation.CapabilityCardHeader
import dev.openchatui.ui.foundation.CapabilityPillButton
import dev.openchatui.ui.foundation.CapabilityPillStyle
import dev.openchatui.ui.foundation.CapabilityRemoteImage
import dev.openchatui.ui.foundation.CapabilityViewContext
import dev.openchatui.ui.foundation.LocalChatTheme
import dev.openchatui.ui.foundation.OpenChatLinks
import dev.openchatui.ui.foundation.accentColor
import dev.openchatui.ui.foundation.bodyStyle
import dev.openchatui.ui.foundation.captionStyle
import dev.openchatui.ui.foundation.cardInsetColor
import dev.openchatui.ui.foundation.hairlineColor
import dev.openchatui.ui.foundation.mutedTextColor
import dev.openchatui.ui.foundation.primaryTextColor
import dev.openchatui.ui.foundation.secondaryTextColor
import dev.openchatui.ui.foundation.successColor
import java.text.NumberFormat
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Scoreboard, schedule, or standings. */
@Composable
public fun SportsCardView(payload: SportsPayload, @Suppress("UNUSED_PARAMETER") context: CapabilityViewContext) {
    CapabilityCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            CapabilityCardHeader(
                title = payload.title ?: payload.league,
                icon = Icons.Outlined.SportsSoccer,
                subtitle = if (payload.title == null) null else payload.league,
            )
            when (payload.kind) {
                SportsPayload.Kind.Scoreboard -> GameRows(payload.games) { ScoreRow(it) }
                SportsPayload.Kind.Schedule -> GameRows(payload.games) { ScheduleRow(it) }
                SportsPayload.Kind.Standings -> Standings(payload.standings)
            }
        }
    }
}

@Composable
private fun GameRows(games: List<SportsPayload.Game>, row: @Composable (SportsPayload.Game) -> Unit) {
    Column {
        games.forEachIndexed { index, game ->
            if (index > 0) CardHairline()
            Column(Modifier.padding(vertical = 10.dp)) { row(game) }
        }
    }
}

private val zone: ZoneId
    get() = ZoneId.systemDefault()

@Composable
private fun ScoreRow(game: SportsPayload.Game) {
    val winner = SportsText.winner(game)
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            TeamLine(game.away, game.awayScore, winner == SportsText.Side.Away, winner == SportsText.Side.Home)
            TeamLine(game.home, game.homeScore, winner == SportsText.Side.Home, winner == SportsText.Side.Away)
        }
        StatusText(game, Modifier.width(104.dp))
    }
}

@Composable
private fun TeamLine(team: SportsPayload.Team, score: Int?, isWinner: Boolean, isLoser: Boolean) {
    val theme = LocalChatTheme.current
    val color = if (isLoser) theme.secondaryTextColor else theme.primaryTextColor
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (team.logoUrl != null) {
            CapabilityRemoteImage(team.logoUrl, Modifier.size(20.dp).clip(CircleShape), contentScale = ContentScale.Fit, placeholderIcon = Icons.Outlined.Shield, maxEdgePx = 96)
        }
        Text(
            SportsText.shortName(team),
            style = theme.bodyStyle(size = 15.0, weight = if (isWinner) FontWeight.Bold else FontWeight.SemiBold).copy(color = color),
            modifier = Modifier.width(48.dp).semantics { contentDescription = team.name },
            maxLines = 1,
        )
        Text(
            team.name,
            style = theme.captionStyle.copy(color = theme.mutedTextColor),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f).clearAndSetSemantics { },
        )
        if (score != null) {
            Text("$score", style = theme.bodyStyle(size = 17.0, weight = if (isWinner) FontWeight.Bold else FontWeight.Medium).copy(color = color))
        }
    }
}

@Composable
private fun StatusText(game: SportsPayload.Game, modifier: Modifier = Modifier) {
    val theme = LocalChatTheme.current
    val isLive = game.status == SportsPayload.Game.Status.Live
    val text = SportsText.status(game)
        ?: game.startDate?.let { DateTimeFormatter.ofPattern("EEE h:mm a", Locale.getDefault()).withZone(zone).format(it) }
        ?: return
    Text(
        text,
        style = theme.captionStyle.copy(
            fontWeight = if (isLive) FontWeight.SemiBold else FontWeight.Normal,
            color = if (isLive) theme.accentColor else theme.secondaryTextColor,
            textAlign = TextAlign.End,
        ),
        maxLines = 2,
        modifier = modifier,
    )
}

@Composable
private fun ScheduleRow(game: SportsPayload.Game) {
    val theme = LocalChatTheme.current
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(SportsText.matchup(game), style = theme.bodyStyle(size = 15.0, weight = FontWeight.SemiBold))
            Text("${game.away.name} at ${game.home.name}", style = theme.captionStyle.copy(color = theme.mutedTextColor), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        val start = game.startDate
        if (start != null && game.status == SportsPayload.Game.Status.Scheduled) {
            val locale = Locale.getDefault()
            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                val style = theme.captionStyle.copy(color = theme.secondaryTextColor)
                Text(DateTimeFormatter.ofPattern("EEE, MMM d", locale).withZone(zone).format(start), style = style)
                Text(DateTimeFormatter.ofPattern("h:mm a", locale).withZone(zone).format(start), style = style)
            }
        } else {
            StatusText(game)
        }
    }
}

@Composable
private fun Standings(standings: List<SportsPayload.Standing>) {
    val showsTies = standings.any { it.ties != null }
    Column {
        StandingsRow("#", "Team", "W", "L", "T", isHeader = true, showsTies = showsTies, modifier = Modifier.padding(bottom = 6.dp))
        standings.sortedBy { it.rank }.forEach { standing ->
            CardHairline()
            StandingsRow(
                "${standing.rank}",
                standing.team.name,
                "${standing.wins}",
                "${standing.losses}",
                "${standing.ties ?: 0}",
                isHeader = false,
                showsTies = showsTies,
                modifier = Modifier
                    .padding(vertical = 9.dp)
                    .clearAndSetSemantics {
                        contentDescription = "${standing.rank}. ${standing.team.name}, ${standing.wins} wins, ${standing.losses} losses"
                    },
            )
        }
    }
}

@Composable
private fun StandingsRow(rank: String, team: String, wins: String, losses: String, ties: String, isHeader: Boolean, showsTies: Boolean, modifier: Modifier) {
    val theme = LocalChatTheme.current
    val style: TextStyle = if (isHeader) {
        theme.captionStyle.copy(fontWeight = FontWeight.SemiBold, color = theme.mutedTextColor)
    } else {
        theme.bodyStyle(size = 15.0)
    }
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(rank, style = style, modifier = Modifier.width(24.dp))
        Text(team, style = style, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        Text(wins, style = style.copy(textAlign = TextAlign.End), modifier = Modifier.width(32.dp))
        Text(losses, style = style.copy(textAlign = TextAlign.End), modifier = Modifier.width(32.dp))
        if (showsTies) Text(ties, style = style.copy(textAlign = TextAlign.End), modifier = Modifier.width(32.dp))
    }
}

/** One product pick, a side-by-side comparison, or a horizontal carousel. */
@Composable
public fun ProductCardView(payload: ProductCardPayload, @Suppress("UNUSED_PARAMETER") context: CapabilityViewContext) {
    val theme = LocalChatTheme.current
    val androidContext = LocalContext.current
    val open: (String) -> Unit = { OpenChatLinks.open(androidContext, it) }
    val title = payload.title?.takeIf { it.isNotEmpty() }
    CapabilityCard(padding = 0.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (title != null && payload.layout != ProductCardPayload.Layout.Single) {
                CapabilityCardHeader(
                    title = title,
                    icon = Icons.Outlined.ShoppingBag,
                    subtitle = CardText.count(payload.products.size, "product", "products"),
                    modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp),
                )
            }
            when (payload.layout) {
                ProductCardPayload.Layout.Single -> payload.products.firstOrNull()?.let {
                    Column(Modifier.padding(16.dp)) { ProductTile(it, 180.dp, open) }
                }
                ProductCardPayload.Layout.Comparison -> Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min).padding(bottom = 4.dp)) {
                    payload.products.take(3).forEachIndexed { index, product ->
                        if (index > 0) Spacer(Modifier.width(1.dp).fillMaxHeight().background(theme.hairlineColor))
                        Column(Modifier.weight(1f).padding(12.dp)) { ProductTile(product, 110.dp, open) }
                    }
                }
                ProductCardPayload.Layout.Carousel -> Row(
                    Modifier
                        .horizontalScroll(rememberScrollState())
                        .padding(start = 16.dp, end = 16.dp, top = if (title == null) 16.dp else 0.dp, bottom = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    payload.products.forEach { product ->
                        Column(Modifier.width(220.dp).clip(RoundedCornerShape(16.dp)).background(theme.cardInsetColor).padding(12.dp)) {
                            ProductTile(product, 120.dp, open)
                        }
                    }
                }
            }
        }
    }
}

/** Image, brand, name, price, rating, highlights, and a View button. */
@Composable
private fun ProductTile(product: ProductCardPayload.Product, imageHeight: Dp, onView: (String) -> Unit) {
    val theme = LocalChatTheme.current
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (product.imageUrl != null) {
            CapabilityRemoteImage(
                product.imageUrl,
                Modifier.fillMaxWidth().height(imageHeight).clip(RoundedCornerShape(12.dp)).background(theme.cardInsetColor),
                contentScale = ContentScale.Fit,
                placeholderIcon = Icons.Outlined.ShoppingBag,
                maxEdgePx = 512,
            )
        }
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            product.brand?.takeIf { it.isNotEmpty() }?.let {
                Text(it, style = theme.captionStyle.copy(color = theme.mutedTextColor), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text(product.name, style = theme.bodyStyle(size = 16.0, weight = FontWeight.SemiBold), maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        product.price?.takeIf { it.isNotEmpty() }?.let { Text(it, style = theme.bodyStyle(size = 16.0, weight = FontWeight.SemiBold)) }
        product.rating?.let { RatingRow(it, product.reviewCount) }
        if (product.highlights.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                product.highlights.forEach { highlight ->
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Icon(Icons.Filled.Check, contentDescription = null, tint = theme.successColor, modifier = Modifier.padding(top = 3.dp).size(12.dp))
                        Text(highlight, style = theme.captionStyle.copy(color = theme.secondaryTextColor))
                    }
                }
            }
        }
        val url = product.url
        if (url != null && CardText.isWebUrl(url)) {
            CapabilityPillButton(
                "View",
                onClick = { onView(url) },
                icon = Icons.AutoMirrored.Filled.OpenInNew,
                style = CapabilityPillStyle.Subtle,
                modifier = Modifier.padding(top = 2.dp).semantics { contentDescription = "View ${product.name}" },
            )
        }
    }
}

@Composable
private fun RatingRow(rating: Double, reviewCount: Int?) {
    val theme = LocalChatTheme.current
    Row(
        Modifier.clearAndSetSemantics { contentDescription = RatingStars.accessibilityText(rating, reviewCount) },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        RatingStars.stars(rating).forEach { star ->
            val icon = when (star) {
                RatingStars.Star.Filled -> Icons.Filled.Star
                RatingStars.Star.Half -> Icons.AutoMirrored.Filled.StarHalf
                RatingStars.Star.Empty -> Icons.Filled.StarBorder
            }
            Icon(icon, contentDescription = null, tint = theme.accentColor, modifier = Modifier.size(12.dp))
        }
        Text(
            String.format(Locale.getDefault(), "%.1f", rating),
            style = theme.captionStyle.copy(fontWeight = FontWeight.SemiBold, color = theme.primaryTextColor),
            modifier = Modifier.padding(start = 3.dp),
        )
        if (reviewCount != null) {
            Text("(${NumberFormat.getIntegerInstance().format(reviewCount)})", style = theme.captionStyle.copy(color = theme.mutedTextColor))
        }
    }
}
