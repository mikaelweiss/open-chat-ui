package dev.openchatui.math

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.style.BaselineShift
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.openchatui.ui.foundation.LocalChatTheme
import dev.openchatui.ui.foundation.primaryTextColor

/**
 * Native Compose equation rendering for inline (`$...$`) and display (`$$...$$`) math.
 *
 * Display math lays out fractions, roots, scripts, and big-operator limits as real stacks with
 * serif italic variables. Inline math is a single [AnnotatedString] so it flows inside a paragraph.
 */
@Composable
public fun LaTeXMathView(latex: String, modifier: Modifier = Modifier, style: MathStyle = MathStyle.Display, fontSize: Double? = null) {
    val theme = LocalChatTheme.current
    val result = remember(latex) { LaTeXParser.parse(latex) }
    val baseSize = fontSize ?: theme.typography.bodySize
    val color = theme.primaryTextColor
    val label = remember(result) { MathPlainText.text(result.nodes) }
    val semantics = Modifier.clearAndSetSemantics { contentDescription = label }
    when (style) {
        MathStyle.Inline -> Text(
            MathInlineText.text(result.nodes, baseSize),
            style = TextStyle(color = color, fontSize = baseSize.sp),
            modifier = modifier.then(semantics),
        )
        MathStyle.Display -> Box(modifier.fillMaxWidth().then(semantics), contentAlignment = Alignment.Center) {
            Box(Modifier.horizontalScroll(rememberScrollState()).padding(vertical = 10.dp, horizontal = 4.dp)) {
                MathRow(result.nodes, baseSize * 1.18, isDisplay = true, color = color)
            }
        }
    }
}

public enum class MathStyle { Inline, Display }

internal object MathFont {
    fun scriptSize(size: Double): Double = maxOf(size * 0.68, 9.0)
}

@Composable
private fun sizeDp(size: Double): Dp = with(LocalDensity.current) { size.sp.toDp() }

@Composable
private fun MathGlyph(text: String, size: Double, color: Color, italic: Boolean = false, modifier: Modifier = Modifier) {
    Text(
        text,
        modifier = modifier,
        style = TextStyle(
            color = color,
            fontSize = size.sp,
            lineHeight = (size * 1.2).sp,
            fontFamily = FontFamily.Serif,
            fontStyle = if (italic) FontStyle.Italic else FontStyle.Normal,
        ),
        softWrap = false,
        maxLines = 1,
    )
}

@Composable
private fun MathRow(nodes: List<MathNode>, size: Double, isDisplay: Boolean, color: Color) {
    val em = sizeDp(size)
    Row(verticalAlignment = Alignment.CenterVertically) {
        nodes.forEachIndexed { index, node ->
            val padding = MathSpacing.functionPadding(nodes, index)
            Box(Modifier.padding(start = if (padding.leading) em * 0.17f else 0.dp, end = if (padding.trailing) em * 0.17f else 0.dp)) {
                MathNodeView(node, size, isDisplay, color)
            }
        }
    }
}

@Composable
private fun MathNodeView(node: MathNode, size: Double, isDisplay: Boolean, color: Color) {
    val em = sizeDp(size)
    val rule = maxOf(1.dp, em * 0.055f)
    when (node) {
        is MathNode.Variable -> MathGlyph(node.value, size, color, italic = true)
        is MathNode.Number -> MathGlyph(node.value, size, color)
        is MathNode.Symbol -> MathGlyph(node.value, size, color)
        is MathNode.Delimiter -> MathGlyph(node.value, size, color)
        is MathNode.Function -> MathGlyph(node.name, size, color)
        is MathNode.Text -> MathGlyph(node.value, size, color)
        is MathNode.Binary -> MathGlyph(node.value, size, color, modifier = Modifier.padding(horizontal = em * 0.22f))
        is MathNode.Space -> Spacer(Modifier.width(em * node.ems.toFloat()).height(1.dp))
        is MathNode.Group -> MathRow(node.nodes, size, isDisplay, color)
        is MathNode.LargeOperator -> MathGlyph(
            node.symbol,
            size * if (isDisplay) 1.6 else 1.2,
            color,
            modifier = Modifier.padding(horizontal = em * 0.08f),
        )
        is MathNode.Fraction -> {
            val partSize = if (isDisplay) size * 0.92 else MathFont.scriptSize(size)
            Column(
                Modifier.width(IntrinsicSize.Max).padding(horizontal = em * 0.12f),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(em * 0.12f),
            ) {
                MathRow(node.numerator, partSize, isDisplay, color)
                Spacer(Modifier.fillMaxWidth().height(rule).background(color))
                MathRow(node.denominator, partSize, isDisplay, color)
            }
        }
        is MathNode.Root -> Row(verticalAlignment = Alignment.Bottom) {
            node.index?.let { index ->
                Box(Modifier.padding(bottom = em * 0.55f)) { MathRow(index, size * 0.5, isDisplay, color) }
            }
            MathGlyph("√", size * 1.1, color)
            Column(Modifier.width(IntrinsicSize.Max)) {
                Spacer(Modifier.fillMaxWidth().height(rule).background(color))
                Box(Modifier.padding(top = em * 0.14f - rule, start = em * 0.06f, end = em * 0.06f)) {
                    MathRow(node.radicand, size, isDisplay, color)
                }
            }
        }
        is MathNode.Scripts -> {
            val scriptSize = MathFont.scriptSize(size)
            if (isDisplay && node.base.takesLimitsInDisplay) {
                Column(
                    Modifier.padding(horizontal = em * 0.06f),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(em * 0.04f),
                ) {
                    node.superscript?.let { MathRow(it, scriptSize, false, color) }
                    MathNodeView(node.base, size, isDisplay, color)
                    node.subscript?.let { MathRow(it, scriptSize, false, color) }
                }
            } else {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(em * 0.04f)) {
                    MathNodeView(node.base, size, isDisplay, color)
                    // Equal-height slots keep the stack centered on the base, so the superscript sits
                    // above the center line and the subscript below it.
                    Column(verticalArrangement = Arrangement.spacedBy(em * 0.18f)) {
                        ScriptSlot(node.superscript, scriptSize, color)
                        ScriptSlot(node.subscript, scriptSize, color)
                    }
                }
            }
        }
        is MathNode.Accent -> {
            if (node.mark == "\u0305") {
                Column(Modifier.width(IntrinsicSize.Max)) {
                    Spacer(Modifier.fillMaxWidth().height(rule).background(color))
                    Box(Modifier.padding(top = em * 0.12f)) { MathRow(node.nodes, size, isDisplay, color) }
                }
            } else {
                Box(contentAlignment = Alignment.TopCenter) {
                    Box(Modifier.padding(top = em * 0.4f)) { MathRow(node.nodes, size, isDisplay, color) }
                    MathGlyph(MathInlineText.spacingAccent(node.mark), size * 0.8, color, modifier = Modifier.offset(y = -em * 0.05f))
                }
            }
        }
    }
}

@Composable
private fun ScriptSlot(nodes: List<MathNode>?, size: Double, color: Color) {
    if (nodes != null) {
        MathRow(nodes, size, false, color)
    } else {
        Spacer(Modifier.width(0.dp).height(sizeDp(size) * 0.8f))
    }
}

/** Builds inline math as one [AnnotatedString], using smaller raised or lowered runs for scripts and fractions. */
public object MathInlineText {
    private val upright = SpanStyle(fontFamily = FontFamily.Serif, fontStyle = FontStyle.Normal)
    private val italic = SpanStyle(fontFamily = FontFamily.Serif, fontStyle = FontStyle.Italic)

    public fun text(latex: String, size: Double): AnnotatedString = text(LaTeXParser.parse(latex).nodes, size)

    public fun text(nodes: List<MathNode>, size: Double): AnnotatedString = buildAnnotatedString {
        withStyle(SpanStyle(fontSize = size.sp)) { appendRow(nodes, size) }
    }

    private fun AnnotatedString.Builder.appendRow(nodes: List<MathNode>, size: Double) {
        nodes.forEachIndexed { index, node ->
            val padding = MathSpacing.functionPadding(nodes, index)
            if (padding.leading) append("\u2009")
            appendNode(node, size)
            if (padding.trailing) append("\u2009")
        }
    }

    private fun AnnotatedString.Builder.scaled(scale: Double, shift: Float?, block: AnnotatedString.Builder.() -> Unit) {
        val style = SpanStyle(fontSize = scale.em(), baselineShift = shift?.let(::BaselineShift))
        withStyle(style) { block() }
    }

    private fun Double.em() = androidx.compose.ui.unit.TextUnit(this.toFloat(), androidx.compose.ui.unit.TextUnitType.Em)

    private fun AnnotatedString.Builder.appendNode(node: MathNode, size: Double) {
        val scriptScale = MathFont.scriptSize(size) / size
        when (node) {
            is MathNode.Variable -> withStyle(italic) { append(node.value) }
            is MathNode.Number -> withStyle(upright) { append(node.value) }
            is MathNode.Symbol -> withStyle(upright) { append(node.value) }
            is MathNode.Delimiter -> withStyle(upright) { append(node.value) }
            is MathNode.Function -> withStyle(upright) { append(node.name) }
            is MathNode.Text -> withStyle(upright) { append(node.value) }
            is MathNode.LargeOperator -> withStyle(upright) { append(node.symbol) }
            is MathNode.Binary -> withStyle(upright) { append("\u2009${node.value}\u2009") }
            is MathNode.Space -> append(if (node.ems >= 1) "\u2003" else "\u2009")
            is MathNode.Group -> appendRow(node.nodes, size)
            is MathNode.Fraction -> {
                scaled(scriptScale, 0.32f / scriptScale.toFloat()) { appendRow(node.numerator, size * scriptScale) }
                withStyle(upright) { append("\u2044") }
                scaled(scriptScale, null) { appendRow(node.denominator, size * scriptScale) }
            }
            is MathNode.Root -> {
                node.index?.let { index ->
                    val scale = scriptScale * 0.85
                    scaled(scale, 0.4f / scale.toFloat()) { appendRow(index, size * scale) }
                }
                withStyle(upright) { append("√") }
                val needsParentheses = node.radicand.size > 1
                if (needsParentheses) withStyle(upright) { append("(") }
                appendRow(node.radicand, size)
                if (needsParentheses) withStyle(upright) { append(")") }
            }
            is MathNode.Scripts -> {
                appendNode(node.base, size)
                node.subscript?.let { scaled(scriptScale, -0.22f / scriptScale.toFloat()) { appendRow(it, size * scriptScale) } }
                node.superscript?.let { scaled(scriptScale, 0.42f / scriptScale.toFloat()) { appendRow(it, size * scriptScale) } }
            }
            is MathNode.Accent -> {
                val plain = MathPlainText.text(node.nodes)
                if (plain.codePointCount(0, plain.length) == 1) {
                    withStyle(if (node.nodes.firstOrNull() is MathNode.Variable) italic else upright) { append(plain + node.mark) }
                } else {
                    appendRow(node.nodes, size)
                }
            }
        }
    }

    /** Standalone glyphs for accents drawn above display math. */
    internal fun spacingAccent(combining: String): String = when (combining) {
        "\u0302" -> "ˆ"
        "\u20D7" -> "→"
        "\u0307" -> "˙"
        "\u0308" -> "¨"
        "\u0303" -> "˜"
        "\u030C" -> "ˇ"
        "\u0306" -> "˘"
        "\u0301" -> "´"
        "\u0300" -> "`"
        else -> "ˆ"
    }
}
