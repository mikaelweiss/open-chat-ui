import Foundation
import SwiftUI
import OpenChatModels
import OpenChatUI
#if os(iOS) || os(macOS)
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif
import WebKit

/// A `WKWebView` locked down for untrusted HTML.
///
/// - Non-persistent website data store: no cookies or storage survive or leak between views.
/// - The CSP from `policy` is injected before any page content.
/// - Only the initial document load is allowed; every other top-level navigation is canceled.
/// - Links open outside the app only when the person taps them, and only for `http` and `https`.
/// - Pages talk to the app only through `window.openChatUI` (`resize`, `sendFollowUp`, `copy`).
public struct SandboxedWebView {
    public var html: String
    public var policy: SandboxCSPPolicy
    public var isScrollEnabled: Bool
    public var onMessage: @MainActor (WidgetBridgeMessage) -> Void
    public var onOpenExternalURL: @MainActor (URL) -> Void

    public init(
        html: String,
        policy: SandboxCSPPolicy = .strict,
        isScrollEnabled: Bool = false,
        onMessage: @escaping @MainActor (WidgetBridgeMessage) -> Void = { _ in },
        onOpenExternalURL: @escaping @MainActor (URL) -> Void = { _ in }
    ) {
        self.html = html
        self.policy = policy
        self.isScrollEnabled = isScrollEnabled
        self.onMessage = onMessage
        self.onOpenExternalURL = onOpenExternalURL
    }

    @MainActor
    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    @MainActor
    private func makeConfiguredWebView(coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: WidgetBridgeScript.source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.add(coordinator, name: WidgetBridgeScript.handlerName)
        configuration.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: configuration)
        #if os(iOS)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = isScrollEnabled
        webView.scrollView.bounces = isScrollEnabled
        #elseif os(macOS)
        webView.setValue(false, forKey: "drawsBackground")
        #endif
        webView.allowsLinkPreview = false
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        coordinator.load(html, policy: policy, in: webView)
        return webView
    }

    @MainActor
    private static func tearDown(_ webView: WKWebView) {
        // The content controller retains its message handler; removing it breaks the cycle.
        webView.configuration.userContentController.removeScriptMessageHandler(forName: WidgetBridgeScript.handlerName)
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
    }

    @MainActor
    public final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var parent: SandboxedWebView
        private(set) var loadedHTML: String?
        private(set) var loadedPolicy: SandboxCSPPolicy?
        private var isAwaitingInitialLoad = false
        private var lastFollowUp: Date?
        private let log = OpenChatLog(category: "Artifacts.WebView")

        /// Follow-ups closer together than this are dropped, so a page can't flood the chat.
        static let followUpInterval: TimeInterval = 1.5

        init(parent: SandboxedWebView) {
            self.parent = parent
        }

        func load(_ html: String, policy: SandboxCSPPolicy, in webView: WKWebView) {
            loadedHTML = html
            loadedPolicy = policy
            isAwaitingInitialLoad = true
            webView.loadHTMLString(policy.inject(into: html), baseURL: nil)
        }

        // MARK: WKScriptMessageHandler

        public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == WidgetBridgeScript.handlerName, message.frameInfo.isMainFrame else { return }
            guard let parsed = WidgetBridgeMessage(body: message.body) else {
                log.debug("Ignored a bridge message with an unexpected shape")
                return
            }
            if case .sendFollowUp = parsed {
                let now = Date()
                if let lastFollowUp, now.timeIntervalSince(lastFollowUp) < Self.followUpInterval { return }
                lastFollowUp = now
            }
            parent.onMessage(parsed)
        }

        // MARK: WKNavigationDelegate

        public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            let url = navigationAction.request.url
            let scheme = url?.scheme?.lowercased()
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true

            if isMainFrame, isAwaitingInitialLoad, scheme == "about" {
                isAwaitingInitialLoad = false
                return .allow
            }
            if !isMainFrame, scheme == "about" {
                return .allow
            }
            if navigationAction.navigationType == .linkActivated, let url, scheme == "http" || scheme == "https" {
                parent.onOpenExternalURL(url)
            } else {
                log.debug("Blocked a navigation from sandboxed content")
            }
            return .cancel
        }

        // MARK: WKUIDelegate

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

#if os(iOS)
extension SandboxedWebView: UIViewRepresentable {
    public func makeUIView(context: Context) -> WKWebView {
        makeConfiguredWebView(coordinator: context.coordinator)
    }

    public func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        webView.scrollView.isScrollEnabled = isScrollEnabled
        if context.coordinator.loadedHTML != html || context.coordinator.loadedPolicy != policy {
            context.coordinator.load(html, policy: policy, in: webView)
        }
    }

    public static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        tearDown(webView)
    }
}
#elseif os(macOS)
extension SandboxedWebView: NSViewRepresentable {
    public func makeNSView(context: Context) -> WKWebView {
        makeConfiguredWebView(coordinator: context.coordinator)
    }

    public func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.loadedHTML != html || context.coordinator.loadedPolicy != policy {
            context.coordinator.load(html, policy: policy, in: webView)
        }
    }

    public static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        tearDown(webView)
    }
}
#endif
#endif

/// Shown where a sandboxed web view can't run on the current platform.
struct WebPreviewUnavailableView: View {
    var title: String

    var body: some View {
        CapabilityUnavailableCard(title: title, message: "Previews aren't available on this platform.", systemImage: "safari")
    }
}
