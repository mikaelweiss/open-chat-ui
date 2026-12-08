import Foundation
import Testing
@testable import OpenChatVoice

@Suite("MultipartFormData")
struct MultipartFormDataTests {
    @Test func framesFieldsAndFileWithCRLFAndClosingBoundary() {
        var form = MultipartFormData(boundary: "B")
        form.addField(name: "model", value: "whisper")
        form.addFile(name: "file", filename: "a.wav", mimeType: "audio/wav", data: Data("RIFF".utf8))
        let body = String(decoding: form.finalizedData(), as: UTF8.self)
        let expected = "--B\r\n"
            + "Content-Disposition: form-data; name=\"model\"\r\n\r\n"
            + "whisper\r\n"
            + "--B\r\n"
            + "Content-Disposition: form-data; name=\"file\"; filename=\"a.wav\"\r\n"
            + "Content-Type: audio/wav\r\n\r\n"
            + "RIFF\r\n"
            + "--B--\r\n"
        #expect(body == expected)
        #expect(form.contentType == "multipart/form-data; boundary=B")
    }

    @Test func preservesBinaryFileBytesExactly() {
        let bytes = Data((0...255).map(UInt8.init))
        var form = MultipartFormData(boundary: "X")
        form.addFile(name: "file", filename: "f.bin", mimeType: "application/octet-stream", data: bytes)
        let data = form.finalizedData()
        #expect(data.range(of: bytes) != nil)
    }

    @Test func hostileFilenameCannotInjectHeaders() {
        var form = MultipartFormData(boundary: "B")
        form.addFile(name: "file", filename: "evil\"\r\nX-Injected: 1.wav", mimeType: "audio/wav\r\nX: y", data: Data())
        let body = String(decoding: form.finalizedData(), as: UTF8.self)
        #expect(!body.contains("\r\nX-Injected"))
        #expect(!body.contains("\r\nX: y"))
        #expect(body.contains("filename=\"evilX-Injected: 1.wav\""))
    }

    @Test func defaultBoundariesAreUnique() {
        #expect(MultipartFormData().boundary != MultipartFormData().boundary)
    }
}
