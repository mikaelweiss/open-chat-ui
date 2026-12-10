import Foundation
import Testing
@testable import OpenChatUI

@Suite("VoiceTurnDetector")
struct VoiceTurnDetectorTests {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func run(_ levels: [(Double, TimeInterval)]) -> [Bool] {
        var detector = VoiceTurnDetector()
        return levels.map { detector.update(level: $0.0, at: start.addingTimeInterval($0.1)) }
    }

    @Test("Silence before anyone speaks never ends the turn")
    func silenceAlone() {
        #expect(run([(0, 0), (0, 2), (0, 5)]) == [false, false, false])
    }

    @Test("A pause after speech ends the turn once it lasts long enough")
    func pauseAfterSpeech() {
        #expect(run([(0.5, 0), (0.02, 0.5), (0.02, 1.0), (0.02, 1.8)]) == [false, false, false, true])
    }

    @Test("Talking again resets the pause")
    func speechResetsPause() {
        #expect(run([(0.5, 0), (0.02, 0.5), (0.5, 1.5), (0.02, 2.0), (0.02, 2.9), (0.02, 3.3)]) == [false, false, false, false, false, true])
    }

    @Test("A very long turn ends on its own")
    func longestTurn() {
        #expect(run([(0.5, 0), (0.5, 30), (0.5, 61)]) == [false, false, true])
    }

    @Test("Durations read as seconds, then minutes and seconds")
    func durationText() {
        #expect(VoiceChatEndedPill.durationText(31.4) == "31s")
        #expect(VoiceChatEndedPill.durationText(125) == "2m 5s")
    }
}
