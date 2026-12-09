import Foundation
import SwiftUI
import OpenChatUI

/// Quiz and flashcards in one card, with a segmented toggle when both are present.
public struct QuizFlashcardsCardView: View {
    public let payload: QuizPayload
    public let artifactID: String
    public let context: any CapabilityViewContext

    @State private var mode: QuizPayload.Mode
    @State private var progress: QuizProgress
    @State private var hasRestored = false

    @Environment(\.chatTheme) private var theme

    public init(payload: QuizPayload, artifactID: String, context: any CapabilityViewContext) {
        self.payload = payload
        self.artifactID = artifactID
        self.context = context
        let initialMode: QuizPayload.Mode
        if payload.questions.isEmpty {
            initialMode = .flashcards
        } else if payload.flashcards.isEmpty {
            initialMode = .quiz
        } else {
            initialMode = payload.defaultMode
        }
        _mode = State(initialValue: initialMode)
        _progress = State(initialValue: QuizProgress(questions: payload.questions))
    }

    private var stateKey: String { "\(artifactID).quiz" }

    public var body: some View {
        CapabilityCard {
            VStack(alignment: .leading, spacing: 16) {
                CapabilityCardHeader(systemImage: "graduationcap", title: payload.title)
                if !payload.questions.isEmpty && !payload.flashcards.isEmpty {
                    Picker("Mode", selection: $mode) {
                        Text("Quiz").tag(QuizPayload.Mode.quiz)
                        Text("Flashcards").tag(QuizPayload.Mode.flashcards)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                switch mode {
                case .quiz:
                    if progress.isShowingResults {
                        results
                    } else if let question = progress.current {
                        questionView(question)
                    }
                case .flashcards:
                    FlashcardDeckView(cards: payload.flashcards)
                }
            }
        }
        .onAppear { restore() }
    }

    // MARK: Quiz

    private func questionView(_ question: QuizPayload.Question) -> some View {
        let selection = progress.selection(for: question)
        return VStack(alignment: .leading, spacing: 12) {
            Text(progress.positionText)
                .font(theme.captionFont.weight(.semibold))
                .foregroundStyle(theme.mutedTextColor)
            Text(question.prompt)
                .font(theme.bodyFont.weight(.semibold))
                .foregroundStyle(theme.primaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                ForEach(Array(question.choices.enumerated()), id: \.offset) { index, choice in
                    choiceRow(question: question, index: index, choice: choice, selection: selection)
                }
            }
            if let selection {
                feedback(isCorrect: question.isCorrect(selection), explanation: question.explanation)
            } else if let hint = question.hint, !hint.isEmpty {
                if progress.isHintRevealed(for: question) {
                    Label(hint, systemImage: "lightbulb")
                        .font(theme.captionFont)
                        .foregroundStyle(theme.secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Button {
                        update { $0.revealHint() }
                    } label: {
                        Label("Show hint", systemImage: "lightbulb")
                            .font(theme.captionFont.weight(.semibold))
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Spacer()
                if progress.isLast {
                    CapabilityPillButton("View results", isEnabled: selection != nil) {
                        update { $0.showResults() }
                    }
                } else {
                    CapabilityPillButton("Next", systemImage: "arrow.right", isEnabled: selection != nil) {
                        update { $0.goNext() }
                    }
                }
            }
        }
    }

    private func choiceRow(question: QuizPayload.Question, index: Int, choice: String, selection: Int?) -> some View {
        let isAnswered = selection != nil
        let isCorrectChoice = index == question.correctIndex
        let isSelected = selection == index
        let highlight: Color? = {
            guard isAnswered else { return nil }
            if isCorrectChoice { return theme.successColor }
            if isSelected { return theme.destructiveColor }
            return nil
        }()
        return Button {
            update { $0.select(index) }
        } label: {
            HStack(spacing: 10) {
                Text(choice)
                    .font(theme.bodyFont(size: 15))
                    .foregroundStyle(theme.primaryTextColor)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isAnswered && isCorrectChoice {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.successColor)
                } else if isSelected {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(theme.destructiveColor)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background((highlight ?? theme.cardInsetColor).opacity(highlight == nil ? 1 : 0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(highlight ?? theme.hairlineColor, lineWidth: highlight == nil ? 1 : 1.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isAnswered)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func feedback(isCorrect: Bool, explanation: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(isCorrect ? "Correct" : "Incorrect", systemImage: isCorrect ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(theme.bodyFont(size: 15, weight: .semibold))
                .foregroundStyle(isCorrect ? theme.successColor : theme.destructiveColor)
            if let explanation, !explanation.isEmpty {
                Text(explanation)
                    .font(theme.captionFont)
                    .foregroundStyle(theme.secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var results: some View {
        VStack(spacing: 14) {
            Text("\(progress.percentCorrect)%")
                .font(theme.bodyFont(size: 44, weight: .bold).monospacedDigit())
                .foregroundStyle(theme.primaryTextColor)
            Text("You got \(progress.correctCount) of \(progress.questions.count) right.")
                .font(theme.bodyFont(size: 15))
                .foregroundStyle(theme.secondaryTextColor)
            HStack(spacing: 10) {
                stat("Correct", value: progress.correctCount, color: theme.successColor)
                stat("Incorrect", value: progress.incorrectCount, color: theme.destructiveColor)
            }
            CapabilityPillButton("Try again", systemImage: "arrow.counterclockwise", style: .outline) {
                update { $0.reset() }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func stat(_ title: String, value: Int, color: Color) -> some View {
        VStack(spacing: 4) {
            Text("\(value)")
                .font(theme.bodyFont(size: 22, weight: .semibold).monospacedDigit())
                .foregroundStyle(color)
            Text(title)
                .font(theme.captionFont)
                .foregroundStyle(theme.secondaryTextColor)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(theme.cardInsetColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: State

    private func update(_ change: (inout QuizProgress) -> Void) {
        withAnimation(.snappy) {
            change(&progress)
        }
        context.persistCardState(progress.jsonValue, forKey: stateKey)
    }

    private func restore() {
        guard !hasRestored else { return }
        hasRestored = true
        if let saved = context.loadCardState(forKey: stateKey) {
            progress = QuizProgress(questions: payload.questions, state: saved)
        }
    }
}

/// Flip cards with Back and Next.
struct FlashcardDeckView: View {
    let cards: [QuizPayload.Flashcard]

    @State private var navigator: StepNavigator
    @State private var isFlipped = false

    @Environment(\.chatTheme) private var theme

    init(cards: [QuizPayload.Flashcard]) {
        self.cards = cards
        _navigator = State(initialValue: StepNavigator(count: cards.count))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if cards.indices.contains(navigator.index) {
                let card = cards[navigator.index]
                Text("Card \(navigator.index + 1) of \(cards.count)")
                    .font(theme.captionFont.weight(.semibold))
                    .foregroundStyle(theme.mutedTextColor)
                ZStack {
                    face(card.front, label: "Front")
                        .opacity(isFlipped ? 0 : 1)
                    face(card.back, label: "Back")
                        .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                        .opacity(isFlipped ? 1 : 0)
                }
                .rotation3DEffect(.degrees(isFlipped ? 180 : 0), axis: (x: 0, y: 1, z: 0))
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.spring(duration: 0.45)) { isFlipped.toggle() }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(isFlipped ? card.back : card.front)
                .accessibilityHint("Double-tap to flip the card.")
                .accessibilityAddTraits(.isButton)
                Text("Tap the card to flip it.")
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
                    .frame(maxWidth: .infinity)
                HStack {
                    CapabilityPillButton("Back", systemImage: "arrow.left", style: .outline, isEnabled: navigator.canGoBack) {
                        move { $0.back() }
                    }
                    Spacer()
                    CapabilityPillButton("Next", systemImage: "arrow.right", isEnabled: navigator.canGoNext) {
                        move { $0.next() }
                    }
                }
            }
        }
    }

    private func face(_ text: String, label: String) -> some View {
        VStack(spacing: 10) {
            Text(label)
                .font(theme.captionFont.weight(.semibold))
                .foregroundStyle(theme.mutedTextColor)
            Text(text)
                .font(theme.bodyFont(size: 20, weight: .semibold))
                .foregroundStyle(theme.primaryTextColor)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 150)
        .background(theme.cardInsetColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(theme.hairlineColor, lineWidth: 1)
        )
    }

    private func move(_ change: (inout StepNavigator) -> Void) {
        isFlipped = false
        withAnimation(.snappy) {
            change(&navigator)
        }
    }
}
