import Foundation
import OpenChatModels
#if canImport(AVFoundation)
import AVFoundation
#endif

/// Plays synthesized audio. Swappable so `VoiceController` can be tested without audio hardware.
@MainActor
public protocol AudioPlaying: AnyObject {
    /// Plays the audio and returns when playback ends or is stopped.
    func play(_ speech: SynthesizedSpeech) async throws
    func stop()
}

/// Records microphone audio. Swappable so `VoiceController` can be tested without audio hardware.
@MainActor
public protocol AudioRecording: AnyObject {
    /// Asks for microphone access if needed, then starts recording.
    func start() async throws
    /// Stops recording and returns the captured audio.
    func stop() throws -> AudioInput
    /// Stops recording and discards the audio.
    func cancel()
    /// Current microphone loudness from 0 (silence) to 1, for level meters.
    var inputLevel: Double { get }
}

extension AudioRecording {
    public var inputLevel: Double { 0 }
}

#if canImport(AVFoundation)

@MainActor
public final class SystemAudioPlayer: NSObject, AudioPlaying, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var continuation: CheckedContinuation<Void, Never>?

    override public init() {
        super.init()
    }

    public func play(_ speech: SynthesizedSpeech) async throws {
        stop()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        #endif
        let player: AVAudioPlayer
        do {
            player = try AVAudioPlayer(data: speech.data)
        } catch {
            throw ChatError(.invalidResponse, diagnostic: "AVAudioPlayer could not decode \(speech.mimeType): \(error)")
        }
        player.delegate = self
        self.player = player
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.continuation = continuation
            if !player.play() {
                finish()
            }
        }
    }

    public func stop() {
        player?.stop()
        finish()
    }

    private func finish() {
        player = nil
        let pending = continuation
        continuation = nil
        pending?.resume()
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.finish() }
    }

    nonisolated public func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        Task { @MainActor in self.finish() }
    }
}

@MainActor
public final class SystemAudioRecorder: AudioRecording {
    private var recorder: AVAudioRecorder?
    private var fileURL: URL?

    public init() {}

    public func start() async throws {
        cancel()
        guard await AVAudioApplication.requestRecordPermission() else {
            throw ChatError(.permissionDenied, diagnostic: "Microphone permission denied")
        }
        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
        } catch {
            throw ChatError(.unknown, diagnostic: "Audio session setup failed: \(error)")
        }
        #endif
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("openchat-recording-\(UUID().uuidString)")
            .appendingPathExtension("m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        do {
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record() else {
                throw ChatError(.unknown, diagnostic: "AVAudioRecorder refused to start")
            }
            self.recorder = recorder
            self.fileURL = url
        } catch {
            throw ChatError.wrap(error)
        }
    }

    public var inputLevel: Double {
        guard let recorder, recorder.isRecording else { return 0 }
        recorder.updateMeters()
        return Self.normalizedLevel(decibels: Double(recorder.averagePower(forChannel: 0)))
    }

    /// Maps average power in dBFS to 0...1, treating -50 dB and below as silence.
    nonisolated static func normalizedLevel(decibels: Double) -> Double {
        min(1, max(0, (decibels + 50) / 50))
    }

    public func stop() throws -> AudioInput {
        guard let recorder, let fileURL else {
            throw ChatError(.invalidRequest, diagnostic: "stop() called while not recording")
        }
        recorder.stop()
        self.recorder = nil
        self.fileURL = nil
        defer { try? FileManager.default.removeItem(at: fileURL) }
        do {
            let data = try Data(contentsOf: fileURL)
            return AudioInput(data: data, filename: "recording.m4a", mimeType: "audio/mp4")
        } catch {
            throw ChatError(.unknown, diagnostic: "Could not read recording: \(error)")
        }
    }

    public func cancel() {
        recorder?.stop()
        recorder?.deleteRecording()
        recorder = nil
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        fileURL = nil
    }
}

#else

/// Audio playback is unavailable on this platform. Calls report that clearly.
@MainActor
public final class SystemAudioPlayer: AudioPlaying {
    public init() {}

    public func play(_ speech: SynthesizedSpeech) async throws {
        throw ChatError(.notConfigured, diagnostic: "AVFoundation is unavailable on this platform")
    }

    public func stop() {}
}

/// Recording is unavailable on this platform. Calls report that clearly.
@MainActor
public final class SystemAudioRecorder: AudioRecording {
    public init() {}

    public func start() async throws {
        throw ChatError(.notConfigured, diagnostic: "AVFoundation is unavailable on this platform")
    }

    public func stop() throws -> AudioInput {
        throw ChatError(.notConfigured, diagnostic: "AVFoundation is unavailable on this platform")
    }

    public func cancel() {}
}

#endif
