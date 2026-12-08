import Foundation
import SwiftUI
import OpenChatUI

/// Recipe preview: photo header, title, servings and step count, ingredients summary, and "Start cooking".
public struct RecipeCardView: View {
    public let payload: RecipePayload
    public let artifactID: String
    public let context: any CapabilityViewContext

    @Environment(\.chatTheme) private var theme

    public init(payload: RecipePayload, artifactID: String, context: any CapabilityViewContext) {
        self.payload = payload
        self.artifactID = artifactID
        self.context = context
    }

    public var body: some View {
        CapabilityCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if payload.imageURL != nil {
                    CapabilityRemoteImage(url: payload.imageURL, placeholderSymbol: "fork.knife")
                        .frame(maxWidth: .infinity)
                        .frame(height: 168)
                        .clipped()
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(payload.title)
                            .font(theme.headlineFont)
                            .foregroundStyle(theme.primaryTextColor)
                        Text(RecipeText.servingsAndSteps(payload))
                            .font(theme.captionFont)
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                    if let summary = payload.summary, !summary.isEmpty {
                        Text(summary)
                            .font(theme.bodyFont(size: 15))
                            .foregroundStyle(theme.secondaryTextColor)
                            .lineLimit(3)
                    }
                    ingredientsRow
                    CapabilityPillButton("Start cooking", systemImage: "fork.knife", fillsWidth: true) {
                        openDetail()
                    }
                }
                .padding(16)
            }
        }
    }

    private var ingredientsRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "basket")
                .font(.system(size: 15))
                .foregroundStyle(theme.secondaryTextColor)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(RecipeText.ingredientCount(payload))
                    .font(theme.bodyFont(size: 15, weight: .semibold))
                    .foregroundStyle(theme.primaryTextColor)
                Text(RecipeText.ingredientPreview(payload))
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(theme.cardInsetColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func openDetail() {
        context.presentSheet(
            title: payload.title,
            content: AnyView(RecipeDetailSheet(recipe: payload, artifactID: artifactID, context: context))
        )
    }
}

/// The "Start cooking" sheet: servings stepper, US/Metric units, scaled ingredients, steps with timers, notes, and Copy.
public struct RecipeDetailSheet: View {
    public let recipe: RecipePayload
    public let artifactID: String
    public let context: any CapabilityViewContext

    @State private var servings: Int
    @State private var system: MeasurementSystem
    @State private var hasRestored = false

    @Environment(\.chatTheme) private var theme

    public init(recipe: RecipePayload, artifactID: String, context: any CapabilityViewContext) {
        self.recipe = recipe
        self.artifactID = artifactID
        self.context = context
        _servings = State(initialValue: recipe.servings)
        _system = State(initialValue: RecipeText.preferredSystem(for: recipe))
    }

    private var stateKey: String { "\(artifactID).recipe" }

    private var displayed: RecipePayload {
        RecipeScaler.convert(RecipeScaler.scale(recipe, toServings: servings), to: system)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            controls
            ingredients
            steps
            if let summary = recipe.summary, !summary.isEmpty {
                section("Notes") {
                    Text(summary)
                        .font(theme.bodyFont)
                        .foregroundStyle(theme.primaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            CapabilityPillButton("Copy recipe", systemImage: "doc.on.doc", style: .outline, fillsWidth: true) {
                context.copyToClipboard(RecipeText.plainText(displayed))
            }
        }
        .onAppear { restore() }
        .onChange(of: servings) { _, _ in save() }
        .onChange(of: system) { _, _ in save() }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Servings")
                    .font(theme.bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                Spacer()
                HStack(spacing: 14) {
                    stepperButton("minus", label: "Fewer servings", isEnabled: servings > RecipeScaler.minimumServings) {
                        servings -= 1
                    }
                    Text("\(servings)")
                        .font(theme.bodyFont.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.primaryTextColor)
                        .frame(minWidth: 28)
                        .accessibilityLabel(CardText.count(servings, "serving", "servings"))
                    stepperButton("plus", label: "More servings", isEnabled: servings < RecipeScaler.maximumServings) {
                        servings += 1
                    }
                }
            }
            Picker("Units", selection: $system) {
                ForEach(MeasurementSystem.allCases, id: \.self) { system in
                    Text(system.displayName).tag(system)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(14)
        .background(theme.cardFillColor, in: RoundedRectangle(cornerRadius: theme.capabilityCardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: theme.capabilityCardRadius, style: .continuous)
                .strokeBorder(theme.hairlineColor, lineWidth: 1)
        )
    }

    private func stepperButton(_ systemImage: String, label: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.primaryTextColor)
                .frame(width: 34, height: 34)
                .background(theme.cardInsetColor, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(label)
    }

    // MARK: Ingredients

    private var ingredients: some View {
        section("Ingredients") {
            ForEach(Array(displayed.ingredients.enumerated()), id: \.element.id) { index, ingredient in
                if index > 0 { CardHairline().padding(.leading, 14) }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(RecipeText.quantityText(ingredient))
                        .font(theme.bodyFont(size: 15, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.primaryTextColor)
                        .frame(width: 84, alignment: .leading)
                    Text(RecipeText.nameText(ingredient))
                        .font(theme.bodyFont(size: 15))
                        .foregroundStyle(theme.primaryTextColor)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Steps

    private var steps: some View {
        section("Steps") {
            ForEach(Array(displayed.steps.enumerated()), id: \.element.id) { index, step in
                if index > 0 { CardHairline().padding(.leading, 14) }
                HStack(alignment: .top, spacing: 12) {
                    Text("\(index + 1)")
                        .font(theme.captionFont.weight(.bold))
                        .foregroundStyle(theme.primaryActionForeground)
                        .frame(width: 24, height: 24)
                        .background(theme.primaryActionFill, in: Circle())
                        .accessibilityLabel("Step \(index + 1)")
                    VStack(alignment: .leading, spacing: 10) {
                        Text(step.text)
                            .font(theme.bodyFont(size: 15))
                            .foregroundStyle(theme.primaryTextColor)
                            .fixedSize(horizontal: false, vertical: true)
                        if let seconds = step.timerSeconds, seconds > 0 {
                            StepTimerView(duration: seconds)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(theme.captionFont.weight(.semibold))
                .foregroundStyle(theme.secondaryTextColor)
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .background(theme.cardFillColor, in: RoundedRectangle(cornerRadius: theme.capabilityCardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: theme.capabilityCardRadius, style: .continuous)
                    .strokeBorder(theme.hairlineColor, lineWidth: 1)
            )
        }
    }

    // MARK: State

    private func restore() {
        guard !hasRestored else { return }
        hasRestored = true
        guard let saved = context.loadCardState(forKey: stateKey) else { return }
        if let value = saved["servings"]?.intValue {
            servings = min(max(value, RecipeScaler.minimumServings), RecipeScaler.maximumServings)
        }
        if let raw = saved["system"]?.stringValue, let savedSystem = MeasurementSystem(rawValue: raw) {
            system = savedSystem
        }
    }

    private func save() {
        guard hasRestored else { return }
        context.persistCardState(
            .object(["servings": .number(Double(servings)), "system": .string(system.rawValue)]),
            forKey: stateKey
        )
    }
}

/// Countdown for a recipe step with Start, Pause, and Reset.
struct StepTimerView: View {
    @State private var timer: CountdownTimer

    @Environment(\.chatTheme) private var theme

    init(duration: Int) {
        _timer = State(initialValue: CountdownTimer(duration: TimeInterval(duration)))
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let now = timeline.date
            let isFinished = timer.isFinished(at: now)
            HStack(spacing: 10) {
                Image(systemName: isFinished ? "checkmark.circle.fill" : "timer")
                    .foregroundStyle(isFinished ? theme.successColor : theme.secondaryTextColor)
                Text(isFinished ? "Done" : CountdownFormatter.string(seconds: timer.remaining(at: now)))
                    .font(theme.bodyFont(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.primaryTextColor)
                    .contentTransition(.numericText(countsDown: true))
                Spacer(minLength: 8)
                if timer.hasProgress {
                    smallButton("Reset", systemImage: "arrow.counterclockwise") { timer.reset() }
                }
                if !isFinished {
                    if timer.isRunning {
                        smallButton("Pause", systemImage: "pause.fill") { timer.pause(at: Date()) }
                    } else {
                        smallButton(timer.hasProgress ? "Resume" : "Start", systemImage: "play.fill") { timer.start(at: Date()) }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(theme.cardInsetColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func smallButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.titleAndIcon)
                .font(theme.captionFont.weight(.semibold))
                .foregroundStyle(theme.primaryTextColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(theme.cardFillColor, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
