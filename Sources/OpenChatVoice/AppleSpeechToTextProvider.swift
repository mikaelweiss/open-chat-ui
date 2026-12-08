import Foundation
import OpenChatModels
#if canImport(Speech) && canImport(AVFoundation)
import AVFoundation
import Speech
#endif

#if canImport(Speech) && canImport(AVFoundation)

/// On-device transcription with `SpeechAnalyzer`, falling back to `SFSpeechRecognizer`.
///
/// Uses `SpeechTranscriber` when the locale supports it, otherwise `DictationTranscriber`.
/// If the analyzer can't run (for example, its assets can't be installed), the older recognizer is used.
public struct AppleSpeechToTextProvider: SpeechToTextProvider {
    public let id = "apple"
    public let displayName = "Apple On-Device"
    public var locale: Locale

    private static let log = OpenChatLog(category: "Voice.AppleSpeech")

    public init(locale: Locale = .current) {
        self.locale = locale
    }

    public func transcribe(_ audio: AudioInput, options: TranscriptionOptions) async throws -> Transcription {
        try VoiceHTTP.requireAudio(audio)
        let locale = options.languageCode.map { Locale(identifier: $0) } ?? self.locale
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("openchat-dictation-\(UUID().uuidString)")
            .appendingPathExtension(audio.fileExtension)
        do {
            try audio.data.write(to: fileURL, options: .atomic)
        } catch {
            throw ChatError(.unknown, diagnostic: "Could not write audio for transcription: \(error)")
        }
        defer { try? FileManager.default.removeItem(at: fileURL) }

        do {
            let text = try await Self.analyze(fileURL: fileURL, locale: locale)
            return Transcription(text: text, languageCode: locale.identifier)
        } catch {
            Self.log.info("SpeechAnalyzer unavailable, using SFSpeechRecognizer: \(error)")
        }
        let text = try await Self.recognize(fileURL: fileURL, locale: locale)
        return Transcription(text: text, languageCode: locale.identifier)
    }

    // MARK: SpeechAnalyzer

    private static func analyze(fileURL: URL, locale: Locale) async throws -> String {
        if let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
            try await installAssets(for: [transcriber])
            let results = transcriber.results
            let collector = Task {
                var text = ""
                for try await result in results where result.isFinal {
                    text += String(result.text.characters)
                }
                return text
            }
            try await run(modules: [transcriber], fileURL: fileURL, collector: collector)
            return try await collector.value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            let transcriber = DictationTranscriber(locale: supported, preset: .longDictation)
            try await installAssets(for: [transcriber])
            let results = transcriber.results
            let collector = Task {
                var text = ""
                for try await result in results where result.isFinal {
                    text += String(result.text.characters)
                }
                return text
            }
            try await run(modules: [transcriber], fileURL: fileURL, collector: collector)
            return try await collector.value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        throw ChatError(.notConfigured, diagnostic: "No on-device transcriber supports \(locale.identifier)")
    }

    private static func installAssets(for modules: [any SpeechModule]) async throws {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            try await request.downloadAndInstall()
        }
    }

    private static func run(modules: [any SpeechModule], fileURL: URL, collector: Task<String, any Error>) async throws {
        let analyzer = SpeechAnalyzer(modules: modules)
        do {
            let file = try AVAudioFile(forReading: fileURL)
            if let lastSample = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: lastSample)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            collector.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    // MARK: SFSpeechRecognizer fallback

    private static func recognize(fileURL: URL, locale: Locale) async throws -> String {
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw ChatError(.permissionDenied, diagnostic: "Speech recognition authorization status \(status.rawValue)")
        }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw ChatError(.notConfigured, diagnostic: "SFSpeechRecognizer unavailable for \(locale.identifier)")
        }
        let request = SFSpeechURLRecognitionRequest(url: fileURL)
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        let once = ResumeOnce()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, any Error>) in
            _ = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    if once.claim() {
                        continuation.resume(throwing: ChatError(.unknown, diagnostic: "SFSpeechRecognizer failed: \(error)"))
                    }
                    return
                }
                if let result, result.isFinal, once.claim() {
                    continuation.resume(returning: result.bestTranscription.formattedString)
                }
            }
        }
    }
}

/// Guards a continuation against the recognizer calling back more than once.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.withLock {
            if claimed { return false }
            claimed = true
            return true
        }
    }
}

#else

/// On-device transcription is unavailable on this platform. Calls report that clearly.
public struct AppleSpeechToTextProvider: SpeechToTextProvider {
    public let id = "apple"
    public let displayName = "Apple On-Device"
    public var locale: Locale

    public init(locale: Locale = .current) {
        self.locale = locale
    }

    public func transcribe(_ audio: AudioInput, options: TranscriptionOptions) async throws -> Transcription {
        throw ChatError(.notConfigured, diagnostic: "The Speech framework is unavailable on this platform")
    }
}

#endif

extension SpeechToTextProvider where Self == AppleSpeechToTextProvider {
    public static func apple(locale: Locale = .current) -> Self {
        AppleSpeechToTextProvider(locale: locale)
    }
}
