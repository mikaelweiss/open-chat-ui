import Foundation

public struct SSEEvent: Sendable, Hashable {
    public var event: String?
    public var data: String
    public var id: String?
    public var retry: Int?

    public init(event: String? = nil, data: String, id: String? = nil, retry: Int? = nil) {
        self.event = event
        self.data = data
        self.id = id
        self.retry = retry
    }

    /// The OpenAI-style end-of-stream sentinel.
    public var isDone: Bool {
        data.trimmingCharacters(in: .whitespaces) == "[DONE]"
    }
}

/// Incremental Server-Sent Events parser following the WHATWG event-stream rules.
///
/// Works on raw bytes so chunk boundaries may fall anywhere, including inside a multi-byte UTF-8
/// sequence or between the CR and LF of a CRLF pair. Hostile input never crashes the parser:
/// invalid UTF-8 is replaced, and oversized lines or events are dropped.
public struct SSEParser: Sendable {
    /// Lines longer than this are discarded.
    public var maxLineBytes: Int
    /// Events whose accumulated data exceed this are discarded.
    public var maxEventBytes: Int

    private var lineBuffer: [UInt8] = []
    private var lineOverflowed = false
    private var skipNextLineFeed = false
    private var sawFirstLine = false

    private var eventType: String?
    private var dataLines: [String] = []
    private var dataByteCount = 0
    private var eventOverflowed = false
    private var lastEventID: String?
    private var retry: Int?

    public init(maxLineBytes: Int = 4 * 1_024 * 1_024, maxEventBytes: Int = 16 * 1_024 * 1_024) {
        self.maxLineBytes = max(1, maxLineBytes)
        self.maxEventBytes = max(1, maxEventBytes)
    }

    public mutating func consume(_ data: Data) -> [SSEEvent] {
        var events: [SSEEvent] = []
        for byte in data {
            if skipNextLineFeed {
                skipNextLineFeed = false
                if byte == 0x0A { continue }
            }
            switch byte {
            case 0x0D:
                skipNextLineFeed = true
                endLine(into: &events)
            case 0x0A:
                endLine(into: &events)
            default:
                if lineBuffer.count < maxLineBytes {
                    lineBuffer.append(byte)
                } else {
                    lineOverflowed = true
                }
            }
        }
        return events
    }

    public mutating func consume(_ text: String) -> [SSEEvent] {
        consume(Data(text.utf8))
    }

    /// Flushes a trailing line and event at end of stream.
    public mutating func finish() -> [SSEEvent] {
        var events: [SSEEvent] = []
        if !lineBuffer.isEmpty || lineOverflowed {
            endLine(into: &events)
        }
        dispatch(into: &events)
        skipNextLineFeed = false
        return events
    }

    private mutating func endLine(into events: inout [SSEEvent]) {
        defer {
            lineBuffer.removeAll(keepingCapacity: true)
            lineOverflowed = false
        }
        if lineOverflowed {
            eventOverflowed = true
            return
        }
        var bytes = lineBuffer[...]
        if !sawFirstLine {
            sawFirstLine = true
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
                bytes = bytes.dropFirst(3)
            }
        }
        if bytes.isEmpty {
            dispatch(into: &events)
            return
        }
        if bytes.first == UInt8(ascii: ":") {
            return
        }
        let field: String
        var value: Substring
        let line = String(decoding: bytes, as: UTF8.self)
        if let colon = line.firstIndex(of: ":") {
            field = String(line[..<colon])
            value = line[line.index(after: colon)...]
            if value.first == " " { value = value.dropFirst() }
        } else {
            field = line
            value = ""
        }
        switch field {
        case "event":
            eventType = String(value)
        case "data":
            dataByteCount += value.utf8.count + 1
            if dataByteCount > maxEventBytes {
                eventOverflowed = true
            } else {
                dataLines.append(String(value))
            }
        case "id":
            if !value.contains("\0") { lastEventID = String(value) }
        case "retry":
            if !value.isEmpty, value.allSatisfy(\.isASCII), value.allSatisfy(\.isNumber) {
                retry = Int(value)
            }
        default:
            break
        }
    }

    private mutating func dispatch(into events: inout [SSEEvent]) {
        defer {
            eventType = nil
            dataLines.removeAll(keepingCapacity: true)
            dataByteCount = 0
            eventOverflowed = false
        }
        guard !eventOverflowed, !dataLines.isEmpty else { return }
        let type = (eventType?.isEmpty ?? true) ? nil : eventType
        events.append(SSEEvent(event: type, data: dataLines.joined(separator: "\n"), id: lastEventID, retry: retry))
    }
}

extension AsyncSequence where Element == Data, Self: Sendable {
    /// Parses a byte-chunk stream into SSE events.
    public func serverSentEvents() -> AsyncThrowingStream<SSEEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var parser = SSEParser()
                do {
                    for try await chunk in self {
                        for event in parser.consume(chunk) {
                            continuation.yield(event)
                        }
                    }
                    for event in parser.finish() {
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
