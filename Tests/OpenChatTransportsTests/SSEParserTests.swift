import Foundation
import Testing
@testable import OpenChatTransports

@Suite("SSE parser")
struct SSEParserTests {
    private func parse(_ chunks: [Data], parser: SSEParser = SSEParser()) -> [SSEEvent] {
        var parser = parser
        var events: [SSEEvent] = []
        for chunk in chunks {
            events += parser.consume(chunk)
        }
        events += parser.finish()
        return events
    }

    private func parse(_ text: String) -> [SSEEvent] {
        parse([Data(text.utf8)])
    }

    @Test func parsesAllFields() {
        let events = parse("event: update\nid: 42\nretry: 1500\ndata: hello\n\n")
        #expect(events == [SSEEvent(event: "update", data: "hello", id: "42", retry: 1500)])
    }

    @Test func splittingAtEveryByteMatchesWholeInput() {
        let text = "event: a\r\ndata: first\r\n\r\n: comment\ndata: line one\ndata: line two\n\ndata: héllo 🌍 世界\r\rdata: [DONE]\n\n"
        let whole = parse(text)
        let bytes = Data(text.utf8)
        let perByte = parse(bytes.map { Data([$0]) })
        #expect(perByte == whole)
        #expect(whole.map(\.data) == ["first", "line one\nline two", "héllo 🌍 世界", "[DONE]"])
        for size in 2...9 {
            #expect(parse(TransportTestSupport.chunks(bytes, size: size)) == whole)
        }
    }

    @Test func crlfSplitAcrossChunksIsOneLineBreak() {
        let events = parse([Data("data: a\r".utf8), Data("\ndata: b\r".utf8), Data("\n\r".utf8), Data("\n".utf8)])
        #expect(events == [SSEEvent(data: "a\nb")])
    }

    @Test func loneCarriageReturnsEndLines() {
        #expect(parse("data: a\rdata: b\r\r").map(\.data) == ["a\nb"])
    }

    @Test func multiByteCharacterSplitInsideSequence() {
        let bytes = Array("data: 🌍\n\n".utf8)
        // The emoji is four bytes starting at offset 6; split in the middle of it.
        let events = parse([Data(bytes[0..<8]), Data(bytes[8...])])
        #expect(events.map(\.data) == ["🌍"])
    }

    @Test func commentsAndUnknownFieldsAreIgnored() {
        let events = parse(": keep-alive\nfoo: bar\ndata: x\n:another\n\n")
        #expect(events == [SSEEvent(data: "x")])
    }

    @Test func onlyOneLeadingSpaceIsStripped() {
        #expect(parse("data:x\n\ndata:  y\n\n").map(\.data) == ["x", " y"])
    }

    @Test func fieldWithoutColonHasEmptyValue() {
        #expect(parse("data\ndata: z\n\n").map(\.data) == ["\nz"])
    }

    @Test func eventsWithoutDataAreNotDispatched() {
        #expect(parse("event: ping\n\nid: 7\n\n").isEmpty)
    }

    @Test func eventTypeResetsBetweenEvents() {
        let events = parse("event: a\ndata: 1\n\ndata: 2\n\n")
        #expect(events.map(\.event) == ["a", nil])
    }

    @Test func idPersistsAcrossEvents() {
        let events = parse("id: 1\ndata: a\n\ndata: b\n\n")
        #expect(events.map(\.id) == ["1", "1"])
    }

    @Test func doneSentinel() {
        let events = parse("data: [DONE]\n\n")
        #expect(events.count == 1)
        #expect(events.first?.isDone == true)
        #expect(SSEEvent(data: "{\"done\":true}").isDone == false)
    }

    @Test func leadingByteOrderMarkIsStripped() {
        var bytes: [UInt8] = [0xEF, 0xBB, 0xBF]
        bytes += Array("data: x\n\n".utf8)
        // Split the BOM itself across chunks.
        #expect(parse([Data(bytes[0..<2]), Data(bytes[2...])]).map(\.data) == ["x"])
    }

    @Test func finishFlushesTrailingEventWithoutBlankLine() {
        var parser = SSEParser()
        #expect(parser.consume("data: partial").isEmpty)
        #expect(parser.finish().map(\.data) == ["partial"])
        #expect(parser.finish().isEmpty)
    }

    @Test func invalidRetryIsIgnored() {
        #expect(parse("retry: 10s\ndata: a\n\n").first?.retry == nil)
    }
}
