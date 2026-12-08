import SwiftUI
import OpenChatUI
import OpenChatVoice

enum LiveProvider: String, CaseIterable, Identifiable {
    case openRouter
    case baseten
    case fireworks
    case deepInfra
    case openAI
    case customProxy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openRouter: return "OpenRouter"
        case .baseten: return "Baseten"
        case .fireworks: return "Fireworks"
        case .deepInfra: return "DeepInfra"
        case .openAI: return "OpenAI"
        case .customProxy: return "Custom proxy"
        }
    }

    var defaultModel: String {
        switch self {
        case .openRouter: return "openai/gpt-oss-120b"
        case .baseten: return "openai/gpt-oss-120b"
        case .fireworks: return "accounts/fireworks/models/gpt-oss-120b"
        case .deepInfra: return "openai/gpt-oss-120b"
        case .openAI: return "gpt-5-mini"
        case .customProxy: return ""
        }
    }

    /// A custom proxy may sign requests itself, so its key is optional.
    var requiresKey: Bool { self != .customProxy }
}

enum SpeechToTextChoice: String, CaseIterable, Identifiable {
    case apple
    case elevenLabs
    case groq
    case openAI
    case deepgram

    var id: String { rawValue }

    var title: String {
        switch self {
        case .apple: return "Apple"
        case .elevenLabs: return "ElevenLabs"
        case .groq: return "Groq"
        case .openAI: return "OpenAI"
        case .deepgram: return "Deepgram"
        }
    }

    var needsKey: Bool { self != .apple }
}

enum ReadAloudChoice: String, CaseIterable, Identifiable {
    case apple
    case elevenLabs
    case groq
    case openAI
    case cartesia

    var id: String { rawValue }

    var title: String {
        switch self {
        case .apple: return "Apple"
        case .elevenLabs: return "ElevenLabs"
        case .groq: return "Groq"
        case .openAI: return "OpenAI"
        case .cartesia: return "Cartesia"
        }
    }

    var needsKey: Bool { self != .apple }
    var needsVoiceID: Bool { self == .elevenLabs || self == .cartesia }
}

/// Picks a real chat endpoint plus independent speech-to-text and Read Aloud providers.
///
/// Keys live only in this sheet's state and the connection built from it. Nothing is saved or logged.
struct LiveSettingsSheet: View {
    let model: HarnessModel

    @State private var provider: LiveProvider = .openRouter
    @State private var apiKey = ""
    @State private var modelID = LiveProvider.openRouter.defaultModel
    @State private var customBaseURL = ""
    @State private var wireFormat: WireFormat = .openResponses

    @State private var speechToText: SpeechToTextChoice = .apple
    @State private var speechToTextKey = ""
    @State private var readAloud: ReadAloudChoice = .apple
    @State private var readAloudKey = ""
    @State private var readAloudVoiceID = ""

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private var theme: ChatTheme { ScenarioFactory.brand.theme(for: colorScheme) }

    var body: some View {
        Form {
            Section {
                Picker("Provider", selection: $provider) {
                    ForEach(LiveProvider.allCases) { provider in
                        Text(provider.title).tag(provider)
                    }
                }
                if provider == .customProxy {
                    TextField("Base URL, for example https://example.com/v1", text: $customBaseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("Format", selection: $wireFormat) {
                        Text("Open Responses").tag(WireFormat.openResponses)
                        Text("Chat Completions").tag(WireFormat.chatCompletions)
                        Text("Auto").tag(WireFormat.auto)
                    }
                }
                SecureField(provider.requiresKey ? "API key" : "API key (optional)", text: $apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Model", text: $modelID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Chat")
            }

            Section {
                Picker("Speech to text", selection: $speechToText) {
                    ForEach(SpeechToTextChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                if speechToText.needsKey {
                    SecureField("\(speechToText.title) API key", text: $speechToTextKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("Dictation")
            } footer: {
                Text("Apple transcribes on this device and doesn't need a key.")
            }

            Section {
                Picker("Read Aloud", selection: $readAloud) {
                    ForEach(ReadAloudChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                if readAloud.needsKey {
                    SecureField("\(readAloud.title) API key", text: $readAloudKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if readAloud.needsVoiceID {
                    TextField("Voice ID", text: $readAloudVoiceID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("Read Aloud")
            } footer: {
                Text("Dictation and Read Aloud use separate providers and keys, so you can mix them.")
            }

            Section {
                Button("Connect") { connect() }
                    .disabled(missingField != nil)
                    .fontWeight(.semibold)
                if let missingField {
                    Text(missingField)
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryTextColor)
                }
                Button("Use sample data") {
                    model.useSampleData()
                    dismiss()
                }
            } footer: {
                Text("Keys stay in memory while the app is open. They aren't saved or logged.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.canvasColor.ignoresSafeArea())
        .navigationTitle("Live endpoint")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
        .onChange(of: provider) { _, newValue in
            modelID = newValue.defaultModel
        }
        .tint(theme.accentColor)
    }

    // MARK: Validation

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var customURL: URL? {
        guard let url = URL(string: trimmed(customBaseURL)), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host() != nil else { return nil }
        return url
    }

    /// What still needs filling in before Connect works, in plain words.
    private var missingField: String? {
        if provider == .customProxy && customURL == nil { return "Enter a base URL that starts with https://." }
        if provider.requiresKey && trimmed(apiKey).isEmpty { return "Enter your \(provider.title) API key." }
        if trimmed(modelID).isEmpty { return "Enter a model name." }
        if speechToText.needsKey && trimmed(speechToTextKey).isEmpty { return "Enter your \(speechToText.title) key for dictation." }
        if readAloud.needsKey && trimmed(readAloudKey).isEmpty { return "Enter your \(readAloud.title) key for Read Aloud." }
        if readAloud.needsVoiceID && trimmed(readAloudVoiceID).isEmpty { return "Enter a \(readAloud.title) voice ID." }
        return nil
    }

    // MARK: Building the connection

    private func connect() {
        guard missingField == nil, let endpoint = makeEndpoint() else { return }
        let audio = AudioConfiguration(transcription: makeSpeechToText(), readAloud: makeReadAloud())
        model.connect(LiveConnection(
            endpoint: endpoint,
            audio: audio,
            summary: "\(provider.title) · \(endpoint.model)"
        ))
        dismiss()
    }

    private func makeEndpoint() -> ChatEndpoint? {
        let key = trimmed(apiKey)
        let auth: ChatAuth = key.isEmpty ? .none : .apiKey(key)
        let model = trimmed(modelID)
        switch provider {
        case .openRouter: return .openRouter(auth: auth, model: model, appName: "OpenChat Harness")
        case .baseten: return .baseten(auth: auth, model: model)
        case .fireworks: return .fireworks(auth: auth, model: model)
        case .deepInfra: return .deepInfra(auth: auth, model: model)
        case .openAI: return .openAI(auth: auth, model: model)
        case .customProxy:
            guard let url = customURL else { return nil }
            return .proxy(baseURL: url, wireFormat: wireFormat, auth: auth, model: model)
        }
    }

    private func makeSpeechToText() -> any SpeechToTextProvider {
        let auth = ChatAuth.apiKey(trimmed(speechToTextKey))
        switch speechToText {
        case .apple: return AppleSpeechToTextProvider()
        case .elevenLabs: return ElevenLabsSpeechToTextProvider(auth: auth)
        case .groq: return GroqSpeechToTextProvider(auth: auth)
        case .openAI: return OpenAISpeechToTextProvider(auth: auth)
        case .deepgram: return DeepgramSpeechToTextProvider(auth: auth)
        }
    }

    private func makeReadAloud() -> any TextToSpeechProvider {
        let auth = ChatAuth.apiKey(trimmed(readAloudKey))
        let voiceID = trimmed(readAloudVoiceID)
        switch readAloud {
        case .apple: return AppleTextToSpeechProvider()
        case .elevenLabs: return ElevenLabsTextToSpeechProvider(auth: auth, voiceID: voiceID)
        case .groq: return GroqTextToSpeechProvider(auth: auth)
        case .openAI: return OpenAITextToSpeechProvider(auth: auth)
        case .cartesia: return CartesiaTextToSpeechProvider(auth: auth, voiceID: voiceID)
        }
    }
}
