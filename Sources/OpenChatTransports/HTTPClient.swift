import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenChatModels

public struct HTTPResponseHead: Sendable, Hashable {
    public var statusCode: Int
    /// Header names are lowercased.
    public var headers: [String: String]

    public init(statusCode: Int, headers: [String: String] = [:]) {
        self.statusCode = statusCode
        self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { _, last in last })
    }

    public var isSuccess: Bool {
        (200..<300).contains(statusCode)
    }

    public var retryAfter: TimeInterval? {
        headers["retry-after"].flatMap(TimeInterval.init)
    }
}

/// Network seam shared by every transport and voice provider, so tests can inject canned responses.
public protocol HTTPClient: Sendable {
    /// Sends a request and returns the full body.
    func data(for request: URLRequest) async throws -> (HTTPResponseHead, Data)
    /// Sends a request and streams body chunks as they arrive.
    func stream(for request: URLRequest) async throws -> (HTTPResponseHead, AsyncThrowingStream<Data, any Error>)
}

extension HTTPClient {
    /// Sends a request and throws a `ChatError` for any non-2xx status.
    public func checkedData(for request: URLRequest) async throws -> Data {
        let (head, body) = try await data(for: request)
        guard head.isSuccess else {
            throw ChatError.http(status: head.statusCode, body: String(decoding: body.prefix(8_192), as: UTF8.self), retryAfter: head.retryAfter)
        }
        return body
    }

    /// Streams a request and throws a `ChatError` (with the error body for diagnostics) for any non-2xx status.
    public func checkedStream(for request: URLRequest) async throws -> AsyncThrowingStream<Data, any Error> {
        let (head, body) = try await stream(for: request)
        guard head.isSuccess else {
            var collected = Data()
            do {
                for try await chunk in body {
                    collected.append(chunk)
                    if collected.count > 8_192 { break }
                }
            } catch {
                // The status code is what matters; a broken error body is not worth surfacing.
            }
            throw ChatError.http(status: head.statusCode, body: String(decoding: collected.prefix(8_192), as: UTF8.self), retryAfter: head.retryAfter)
        }
        return body
    }
}

/// `URLSession`-backed client. Streams line-sized chunks on Apple platforms.
public struct URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (HTTPResponseHead, Data) {
        do {
            let (data, response) = try await session.data(for: request)
            return (Self.head(from: response), data)
        } catch {
            throw ChatError.wrap(error)
        }
    }

    public func stream(for request: URLRequest) async throws -> (HTTPResponseHead, AsyncThrowingStream<Data, any Error>) {
        #if canImport(Darwin)
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            throw ChatError.wrap(error)
        }
        let stream = AsyncThrowingStream<Data, any Error> { continuation in
            let task = Task {
                var buffer = Data()
                buffer.reserveCapacity(4_096)
                do {
                    for try await byte in bytes {
                        buffer.append(byte)
                        if byte == UInt8(ascii: "\n") || buffer.count >= 4_096 {
                            continuation.yield(buffer)
                            buffer.removeAll(keepingCapacity: true)
                        }
                    }
                    if !buffer.isEmpty { continuation.yield(buffer) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: ChatError.wrap(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return (Self.head(from: response), stream)
        #else
        let (head, data) = try await self.data(for: request)
        let stream = AsyncThrowingStream<Data, any Error> { continuation in
            continuation.yield(data)
            continuation.finish()
        }
        return (head, stream)
        #endif
    }

    private static func head(from response: URLResponse) -> HTTPResponseHead {
        guard let http = response as? HTTPURLResponse else {
            return HTTPResponseHead(statusCode: 200)
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            headers[String(describing: key)] = String(describing: value)
        }
        return HTTPResponseHead(statusCode: http.statusCode, headers: headers)
    }
}

extension URLRequest {
    /// JSON POST request with the standard headers every OpenAI-compatible API expects.
    public static func jsonPost(url: URL, body: Data, accept: String = "application/json", headers: [String: String] = [:]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }
}

extension URL {
    /// Appends a path like `responses` or `/chat/completions` without doubling slashes.
    public func appendingEndpointPath(_ path: String) -> URL {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return appending(path: trimmed)
    }
}
