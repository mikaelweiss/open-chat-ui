import Foundation

/// Builds a `multipart/form-data` body with deterministic framing.
public struct MultipartFormData: Sendable {
    public let boundary: String
    private var body = Data()

    public init(boundary: String = "OpenChatBoundary-\(UUID().uuidString)") {
        self.boundary = boundary
    }

    /// Value for the `Content-Type` request header.
    public var contentType: String {
        "multipart/form-data; boundary=\(boundary)"
    }

    public mutating func addField(name: String, value: String) {
        appendBoundary()
        append("Content-Disposition: form-data; name=\"\(Self.sanitize(name))\"\r\n\r\n")
        append(value)
        append("\r\n")
    }

    public mutating func addFile(name: String, filename: String, mimeType: String, data: Data) {
        appendBoundary()
        append("Content-Disposition: form-data; name=\"\(Self.sanitize(name))\"; filename=\"\(Self.sanitize(filename))\"\r\n")
        append("Content-Type: \(Self.sanitize(mimeType))\r\n\r\n")
        body.append(data)
        append("\r\n")
    }

    /// The complete body, including the closing boundary.
    public func finalizedData() -> Data {
        var result = body
        result.append(Data("--\(boundary)--\r\n".utf8))
        return result
    }

    private mutating func appendBoundary() {
        append("--\(boundary)\r\n")
    }

    private mutating func append(_ text: String) {
        body.append(Data(text.utf8))
    }

    /// Strips characters that could break out of a header line or quoted parameter.
    static func sanitize(_ value: String) -> String {
        String(value.unicodeScalars.filter { $0 != "\r" && $0 != "\n" && $0 != "\"" && $0 != "\0" })
    }
}
