import Foundation
import Testing
@testable import OpenChatTransports

/// Malformed and adversarial streams must never crash the parser or exceed its limits.
@Suite("SSE hostile input")
struct SSEHostileInputTests {
    /// Deterministic linear congruential generator so failures are reproducible.
    struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private func run(_ chunks: [Data], parser: SSEParser) -> [SSEEvent] {
        var parser = parser
        var events: [SSEEvent] = []
        for chunk in chunks { events += parser.consume(chunk) }
        events += parser.finish()
        return events
    }

    @Test func randomByteSweepIsChunkingIndependentAndBounded() {
        var rng = SeededGenerator(state: 0x5EED)
        // Bias toward bytes that drive the state machine.
        let alphabet: [UInt8] = Array("data: event:id:retry:\r\n\n:[DONE]".utf8) + [0x00, 0xFF, 0xFE, 0xC3, 0xA9, 0xF0, 0x9F, 0xEF, 0xBB, 0xBF]
        let limits = SSEParser(maxLineBytes: 128, maxEventBytes: 256)
        for _ in 0..<300 {
            let length = Int.random(in: 0...1_500, using: &rng)
            var bytes: [UInt8] = []
            bytes.reserveCapacity(length)
            for _ in 0..<length {
                bytes.append(Bool.random(using: &rng) ? alphabet.randomElement(using: &rng)! : UInt8.random(in: 0...255, using: &rng))
            }
            let data = Data(bytes)
            let whole = run([data], parser: limits)
            var chunks: [Data] = []
            var index = 0
            while index < bytes.count {
                let size = Int.random(in: 1...17, using: &rng)
                let end = min(index + size, bytes.count)
                chunks.append(Data(bytes[index..<end]))
                index = end
            }
            #expect(run(chunks, parser: limits) == whole)
            for event in whole {
                #expect(event.data.utf8.count <= 256)
            }
        }
    }

    @Test func invalidUTF8IsReplacedNotFatal() {
        var bytes = Array("data: ".utf8)
        bytes += [0xFF, 0xFE, 0xC3]
        bytes += Array("\n\n".utf8)
        let events = run([Data(bytes)], parser: SSEParser())
        #expect(events.count == 1)
        #expect(events.first?.data.contains("\u{FFFD}") == true)
    }

    @Test func nulBytesDoNotBreakParsingAndPoisonIDsAreIgnored() {
        var bytes = Array("id: a".utf8) + [0x00] + Array("b\ndata: x".utf8) + [0x00] + Array("y\n\n".utf8)
        bytes += Array("data: next\n\n".utf8)
        let events = run([Data(bytes)], parser: SSEParser())
        #expect(events.map(\.data) == ["x\u{0}y", "next"])
        #expect(events.allSatisfy { $0.id == nil })
    }

    @Test func oversizedLineDropsOnlyThatEvent() {
        let giant = "data: " + String(repeating: "x", count: 10_000) + "\n\n"
        let events = run([Data((giant + "data: ok\n\n").utf8)], parser: SSEParser(maxLineBytes: 64))
        #expect(events.map(\.data) == ["ok"])
    }

    @Test func oversizedEventAcrossManyLinesIsDropped() {
        let many = String(repeating: "data: 0123456789\n", count: 200) + "\n"
        let events = run([Data((many + "data: after\n\n").utf8)], parser: SSEParser(maxEventBytes: 512))
        #expect(events.map(\.data) == ["after"])
    }

    @Test func endlessDataWithoutBlankLineStaysBounded() {
        var parser = SSEParser(maxEventBytes: 1_024)
        for _ in 0..<5_000 {
            #expect(parser.consume("data: x\n").isEmpty)
        }
        #expect(parser.consume("\n").isEmpty)
        #expect(parser.consume("data: after\n\n").map(\.data) == ["after"])
    }

    @Test func onlyLineBreaksProduceNoEvents() {
        let data = Data(String(repeating: "\r", count: 10_000).utf8) + Data(String(repeating: "\r\n", count: 10_000).utf8)
        #expect(run([data], parser: SSEParser()).isEmpty)
    }

    @Test func emptyAndColonOnlyInput() {
        #expect(run([Data()], parser: SSEParser()).isEmpty)
        #expect(run([Data(":::\n\n:\n".utf8)], parser: SSEParser()).isEmpty)
    }
}
