package dev.openchatui.math

import dev.openchatui.core.CapabilityContext
import dev.openchatui.core.CapabilityResult
import dev.openchatui.core.ChatCapability
import dev.openchatui.core.failure
import dev.openchatui.models.ApprovalPolicy
import dev.openchatui.models.ChatToolDefinition
import dev.openchatui.ui.foundation.CapabilityViewRegistry

/**
 * LaTeX math rendering. Math arrives inside Markdown (`$...$` and `$$...$$`), so this capability
 * has no tools; it exists so math shows up alongside other capabilities in settings and registries.
 */
public class MathCapability : ChatCapability {
    override val id: String = CAPABILITY_ID
    override val displayName: String = "Math"
    override val systemImage: String = "function"
    override val tools: List<ChatToolDefinition> = emptyList()
    override val defaultApprovalPolicy: ApprovalPolicy = ApprovalPolicy.AlwaysAllow

    override suspend fun execute(toolName: String, argumentsJson: String, context: CapabilityContext): CapabilityResult =
        CapabilityResult.failure("Math doesn't have any tools to run.")

    public companion object {
        public const val CAPABILITY_ID: String = "math.latex"
    }
}

/** Renders `$...$` and `$$...$$` in assistant messages with [LaTeXMathView]. */
public fun CapabilityViewRegistry.registerMath(): List<ChatCapability> {
    registerMathRenderer(
        inline = { latex, theme -> MathInlineText.text(latex, theme.typography.bodySize) },
        display = { latex, _ -> LaTeXMathView(latex, style = MathStyle.Display) },
    )
    return listOf(MathCapability())
}
