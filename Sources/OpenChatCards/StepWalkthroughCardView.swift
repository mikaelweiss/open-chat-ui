import Foundation
import SwiftUI
import OpenChatUI

/// One step at a time, with numbered step indicators, Back and Next, and "View all steps".
public struct StepWalkthroughCardView: View {
    public let payload: StepCardPayload
    public let context: any CapabilityViewContext

    @State private var navigator: StepNavigator

    @Environment(\.chatTheme) private var theme

    public init(payload: StepCardPayload, context: any CapabilityViewContext) {
        self.payload = payload
        self.context = context
        _navigator = State(initialValue: StepNavigator(count: payload.steps.count))
    }

    public var body: some View {
        CapabilityCard {
            VStack(alignment: .leading, spacing: 14) {
                CapabilityCardHeader(
                    systemImage: "list.number",
                    title: payload.title,
                    subtitle: CardText.count(payload.steps.count, "step", "steps")
                )
                indicators
                if payload.steps.indices.contains(navigator.index) {
                    stepCard(payload.steps[navigator.index])
                        .id(navigator.index)
                        .transition(.opacity)
                }
                HStack(spacing: 10) {
                    CapabilityPillButton("Back", systemImage: "arrow.left", style: .outline, isEnabled: navigator.canGoBack) {
                        withAnimation(.snappy) { navigator.back() }
                    }
                    Spacer()
                    CapabilityPillButton("Next", systemImage: "arrow.right", isEnabled: navigator.canGoNext) {
                        withAnimation(.snappy) { navigator.next() }
                    }
                }
                Button(action: showAllSteps) {
                    Text("View all steps")
                        .font(theme.captionFont.weight(.semibold))
                        .foregroundStyle(theme.secondaryTextColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var indicators: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(payload.steps.indices, id: \.self) { index in
                    let isCurrent = index == navigator.index
                    Button {
                        withAnimation(.snappy) { navigator.select(index) }
                    } label: {
                        Text("\(index + 1)")
                            .font(theme.captionFont.weight(.semibold).monospacedDigit())
                            .foregroundStyle(isCurrent ? theme.primaryActionForeground : (index < navigator.index ? theme.primaryTextColor : theme.mutedTextColor))
                            .frame(width: 30, height: 30)
                            .background(isCurrent ? theme.primaryActionFill : theme.cardInsetColor, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Step \(index + 1)")
                    .accessibilityAddTraits(isCurrent ? .isSelected : [])
                }
            }
        }
    }

    private func stepCard(_ step: StepCardPayload.Step) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if step.imageURL != nil {
                CapabilityRemoteImage(url: step.imageURL)
                    .frame(maxWidth: .infinity)
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
            }
            Text(navigator.positionText)
                .font(theme.captionFont.weight(.semibold))
                .foregroundStyle(theme.mutedTextColor)
            Text(step.title)
                .font(theme.bodyFont.weight(.semibold))
                .foregroundStyle(theme.primaryTextColor)
            Text(step.detail)
                .font(theme.bodyFont(size: 15))
                .foregroundStyle(theme.secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.cardInsetColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func showAllSteps() {
        context.presentSheet(title: payload.title, content: AnyView(AllStepsList(steps: payload.steps)))
    }
}

/// Every step in order, for the "View all steps" sheet.
struct AllStepsList: View {
    let steps: [StepCardPayload.Step]

    @Environment(\.chatTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                if index > 0 { CardHairline().padding(.leading, 52) }
                HStack(alignment: .top, spacing: 12) {
                    Text("\(index + 1)")
                        .font(theme.captionFont.weight(.bold))
                        .foregroundStyle(theme.primaryActionForeground)
                        .frame(width: 26, height: 26)
                        .background(theme.primaryActionFill, in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.title)
                            .font(theme.bodyFont.weight(.semibold))
                            .foregroundStyle(theme.primaryTextColor)
                        Text(step.detail)
                            .font(theme.bodyFont(size: 15))
                            .foregroundStyle(theme.secondaryTextColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .accessibilityElement(children: .combine)
            }
        }
        .background(theme.cardFillColor, in: RoundedRectangle(cornerRadius: theme.capabilityCardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: theme.capabilityCardRadius, style: .continuous)
                .strokeBorder(theme.hairlineColor, lineWidth: 1)
        )
    }
}
