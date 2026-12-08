import Foundation
import OpenChatModels

/// A validated message from sandboxed HTML through `window.openChatUI`.
///
/// Anything that isn't one of these three shapes, or breaks their limits, is ignored.
public enum WidgetBridgeMessage: Sendable, Hashable {
    /// The content's height in points, clamped to `heightRange`.
    case resize(height: Double)
    /// Text to send as the person's next message.
    case sendFollowUp(String)
    case copy(String)

    public static let maximumTextLength = 4_000
    public static let heightRange: ClosedRange<Double> = 60...2_000

    /// Parses a `WKScriptMessage` body (a dictionary bridged from a JavaScript object).
    public init?(body: Any) {
        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body),
              let json = JSONValue.parse(data) else { return nil }
        self.init(json: json)
    }

    public init?(json: JSONValue) {
        guard case .object(let object) = json, let type = object["type"]?.stringValue else { return nil }
        switch type {
        case "resize":
            guard let height = object["height"]?.doubleValue, height.isFinite else { return nil }
            self = .resize(height: min(max(height, Self.heightRange.lowerBound), Self.heightRange.upperBound))
        case "sendFollowUp":
            guard let text = Self.validText(object["text"]) else { return nil }
            self = .sendFollowUp(text)
        case "copy":
            guard let text = Self.validText(object["text"]) else { return nil }
            self = .copy(text)
        default:
            return nil
        }
    }

    private static func validText(_ value: JSONValue?) -> String? {
        guard let raw = value?.stringValue else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= maximumTextLength else { return nil }
        return text
    }
}

/// The script that defines `window.openChatUI` before any page script runs.
enum WidgetBridgeScript {
    static let handlerName = "openChatUI"

    static let source = """
    (function () {
      if (window.openChatUI) { return; }
      function post(message) {
        try { window.webkit.messageHandlers.\(handlerName).postMessage(message); } catch (error) {}
      }
      var api = Object.freeze({
        resize: function (height) { post({ type: 'resize', height: Number(height) }); },
        sendFollowUp: function (text) { post({ type: 'sendFollowUp', text: String(text) }); },
        copy: function (text) { post({ type: 'copy', text: String(text) }); }
      });
      Object.defineProperty(window, 'openChatUI', { value: api, writable: false, configurable: false });
      function report() {
        var root = document.documentElement;
        var body = document.body;
        var height = Math.max(root ? root.scrollHeight : 0, body ? body.scrollHeight : 0);
        if (height > 0) { api.resize(Math.ceil(height)); }
      }
      window.addEventListener('load', report);
      document.addEventListener('DOMContentLoaded', function () {
        report();
        if (window.ResizeObserver && document.body) { new ResizeObserver(report).observe(document.body); }
      });
    })();
    """
}
