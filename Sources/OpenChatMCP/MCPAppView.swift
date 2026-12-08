import Foundation
import SwiftUI
import OpenChatUI
#if os(iOS)
import UIKit
import WebKit
#endif

/// Isolation rules for MCP App HTML. Kept separate from `OpenChatArtifacts`, since L4 modules
/// can't depend on each other; the policy is the same strict default.
enum MCPAppSandbox {
    static let contentSecurityPolicy = "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:;"
    static let handlerName = "openChatUI"
    static let maximumTextLength = 4_000
    static let heightRange: ClosedRange<Double> = 60...2_000

    enum Message: Equatable {
        case resize(Double)
        case sendFollowUp(String)
    }

    // Same rules as `SandboxCSPPolicy.inject`: start tags with well-formed attributes, no `<` or `>`
    // in quoted values, and HTML whitespace only, so the match ends where the HTML parser ends the
    // tag, and the preamble is
    // matched as one anchored pattern. Anything unusual falls back to a new head at the start.
    static let headStartTagPattern = #"<head(?:[ \t\n\f\r]+[^ \t\n\f\r"'<>=/]+(?:[ \t\n\f\r]*=[ \t\n\f\r]*(?:"[^"<>]*"|'[^'<>]*'|[^ \t\n\f\r"'<>=`]+))?)*[ \t\n\f\r]*>"#
    static let documentPreamblePattern = #"\A(?:[ \t\n\f\r]|<!doctype[^>]*>|<html(?:[ \t\n\f\r]+[^ \t\n\f\r"'<>=/]+(?:[ \t\n\f\r]*=[ \t\n\f\r]*(?:"[^"]*"|'[^']*'|[^ \t\n\f\r"'<>=`]+))?)*[ \t\n\f\r]*>)*\z"#

    /// Places the CSP meta tag before any page content.
    static func inject(into html: String) -> String {
        let meta = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(contentSecurityPolicy.replacingOccurrences(of: "'", with: "&#39;"))\">"
        if let head = html.range(of: headStartTagPattern, options: [.regularExpression, .caseInsensitive]),
           String(html[..<head.lowerBound]).range(of: documentPreamblePattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return String(html[..<head.upperBound]) + meta + String(html[head.upperBound...])
        }
        let wrapped = "<head>" + meta + "</head>"
        if let doctype = html.range(of: #"^[ \t\n\f\r]*<!doctype[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            return String(html[..<doctype.upperBound]) + wrapped + String(html[doctype.upperBound...])
        }
        return wrapped + html
    }

    /// Accepts only `{type: "resize", height}` and `{type: "sendFollowUp", text}`.
    static func parse(_ json: JSONValue) -> Message? {
        guard let type = json["type"]?.stringValue else { return nil }
        switch type {
        case "resize":
            guard let height = json["height"]?.doubleValue, height.isFinite else { return nil }
            return .resize(min(max(height, heightRange.lowerBound), heightRange.upperBound))
        case "sendFollowUp":
            guard let text = json["text"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, text.count <= maximumTextLength else { return nil }
            return .sendFollowUp(text)
        default:
            return nil
        }
    }

    static func parse(body: Any) -> Message? {
        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body),
              let json = JSONValue.parse(data) else { return nil }
        return parse(json)
    }

    static let bridgeScript = """
    (function () {
      if (window.openChatUI) { return; }
      function post(message) {
        try { window.webkit.messageHandlers.\(handlerName).postMessage(message); } catch (error) {}
      }
      var api = Object.freeze({
        resize: function (height) { post({ type: 'resize', height: Number(height) }); },
        sendFollowUp: function (text) { post({ type: 'sendFollowUp', text: String(text) }); }
      });
      Object.defineProperty(window, 'openChatUI', { value: api, writable: false, configurable: false });
      function report() {
        var body = document.body;
        var height = Math.max(document.documentElement.scrollHeight, body ? body.scrollHeight : 0);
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

#if os(iOS)
/// Sandboxed web view for MCP App UI: non-persistent storage, strict CSP, no navigation away from
/// the initial document, links opened outside only on tap, and a bridge limited to resize and follow-ups.
public struct MCPAppWebView: UIViewRepresentable {
    public var html: String
    public var onResize: @MainActor (Double) -> Void
    public var onFollowUp: @MainActor (String) -> Void
    public var onOpenExternalURL: @MainActor (URL) -> Void

    public init(
        html: String,
        onResize: @escaping @MainActor (Double) -> Void = { _ in },
        onFollowUp: @escaping @MainActor (String) -> Void = { _ in },
        onOpenExternalURL: @escaping @MainActor (URL) -> Void = { _ in }
    ) {
        self.html = html
        self.onResize = onResize
        self.onFollowUp = onFollowUp
        self.onOpenExternalURL = onOpenExternalURL
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: MCPAppSandbox.bridgeScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.add(context.coordinator, name: MCPAppSandbox.handlerName)
        configuration.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.allowsLinkPreview = false
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        context.coordinator.load(html, in: webView)
        return webView
    }

    public func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.loadedHTML != html {
            context.coordinator.load(html, in: webView)
        }
    }

    public static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: MCPAppSandbox.handlerName)
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }

    @MainActor
    public final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var parent: MCPAppWebView
        private(set) var loadedHTML: String?
        private var isAwaitingInitialLoad = false
        private var lastFollowUp: Date?

        init(parent: MCPAppWebView) {
            self.parent = parent
        }

        func load(_ html: String, in webView: WKWebView) {
            loadedHTML = html
            isAwaitingInitialLoad = true
            webView.loadHTMLString(MCPAppSandbox.inject(into: html), baseURL: nil)
        }

        public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == MCPAppSandbox.handlerName, message.frameInfo.isMainFrame,
                  let parsed = MCPAppSandbox.parse(body: message.body) else { return }
            switch parsed {
            case .resize(let height):
                parent.onResize(height)
            case .sendFollowUp(let text):
                let now = Date()
                if let lastFollowUp, now.timeIntervalSince(lastFollowUp) < 1.5 { return }
                lastFollowUp = now
                parent.onFollowUp(text)
            }
        }

        public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            let scheme = navigationAction.request.url?.scheme?.lowercased()
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            if isMainFrame, isAwaitingInitialLoad, scheme == "about" {
                isAwaitingInitialLoad = false
                return .allow
            }
            if !isMainFrame, scheme == "about" {
                return .allow
            }
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url, scheme == "http" || scheme == "https" {
                parent.onOpenExternalURL(url)
            }
            return .cancel
        }

        public func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            let scheme = navigationAction.request.url?.scheme?.lowercased()
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url, scheme == "http" || scheme == "https" {
                parent.onOpenExternalURL(url)
            }
            return nil
        }
    }
}
#endif

/// Inline card for an MCP App: server name, title, and the app's sandboxed UI.
public struct MCPAppCardView: View {
    public let artifact: ArtifactItem
    public let context: any CapabilityViewContext

    private let payload: MCPAppPayload?

    @State private var height: CGFloat = 240

    @Environment(\.chatTheme) private var theme
    @Environment(\.openURL) private var openURL

    public init(artifact: ArtifactItem, context: any CapabilityViewContext) {
        self.artifact = artifact
        self.context = context
        if let decoded = try? artifact.decodePayload(MCPAppPayload.self) {
            payload = decoded
        } else if case .inline(let html) = artifact.storage {
            payload = MCPAppPayload(title: artifact.title, html: html, serverID: "")
        } else {
            payload = nil
        }
    }

    public var body: some View {
        if let payload {
            CapabilityCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    CapabilityCardHeader(systemImage: "server.rack", title: payload.title, subtitle: payload.serverName)
                        .padding(.horizontal, 16)
                        .padding(.top, 14)
                        .padding(.bottom, 4)
                    #if os(iOS)
                    MCPAppWebView(
                        html: payload.html,
                        onResize: { newHeight in
                            let target = CGFloat(newHeight)
                            guard abs(target - height) > 1 else { return }
                            withAnimation(.snappy(duration: 0.2)) { height = target }
                        },
                        onFollowUp: { text in context.sendFollowUp(text) },
                        onOpenExternalURL: { url in openURL(url) }
                    )
                    .frame(height: height)
                    #else
                    Text("Previews aren't available on this platform.")
                        .font(theme.captionFont)
                        .foregroundStyle(theme.mutedTextColor)
                        .padding(16)
                    #endif
                }
            }
        } else {
            CapabilityUnavailableCard(title: artifact.title)
        }
    }
}

extension CapabilityViewRegistry {
    /// Registers the inline renderer for MCP App UI returned by `MCPConnectorCapability`.
    ///
    /// Returns no capabilities: add an `MCPConnectorCapability` per server the person connects.
    @discardableResult
    public func registerMCPApps() -> [any ChatCapability] {
        registerArtifactView(capabilityID: MCPConnectorCapability.appCapabilityID) { artifact, context in
            AnyView(MCPAppCardView(artifact: artifact, context: context))
        }
        return []
    }
}
