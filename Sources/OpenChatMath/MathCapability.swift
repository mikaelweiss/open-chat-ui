import Foundation
import SwiftUI
import OpenChatUI

/// LaTeX math rendering. Math arrives inside Markdown (`$...$` and `$$...$$`), so this capability
/// has no tools; it exists so math shows up alongside other capabilities in settings and registries.
public struct MathCapability: ChatCapability {
    public static let capabilityID = "math.latex"

    public let id = MathCapability.capabilityID
    public let displayName = "Math"
    public let systemImage = "function"
    public let tools: [ChatToolDefinition] = []
    public let defaultApprovalPolicy: ApprovalPolicy = .alwaysAllow

    public init() {}

    public func execute(toolName: String, argumentsJSON: String, context: CapabilityContext) async throws -> CapabilityResult {
        .failure("Math doesn't have any tools to run.")
    }
}

extension CapabilityViewRegistry {
    /// Renders `$...$` and `$$...$$` in assistant messages with `LaTeXMathView`.
    @discardableResult
    public func registerMath() -> [any ChatCapability] {
        registerMathRenderer(
            inline: { latex, theme in
                MathInlineText.text(for: latex, size: CGFloat(theme.typography.bodySize), color: theme.primaryTextColor)
            },
            display: { latex, theme in
                AnyView(
                    LaTeXMathView(latex, style: .display)
                        .environment(\.chatTheme, theme)
                )
            }
        )
        return [MathCapability()]
    }
}
