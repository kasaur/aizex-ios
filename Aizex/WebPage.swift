import Foundation
import WebKit

/// One WKWebView inside the app's small "browser tab" stack.
final class WebPage {
    let webView: WKWebView

    /// The most recent internal URL this page visited (or tried to visit).
    var lastKnownURL: String?

    /// The URL of a navigation that is currently in flight.
    var pendingURL: String?

    /// Message shown in the error panel when the page failed to load.
    var failure: String?

    /// True once any document (including about:blank) has committed. Used to
    /// recognize popup windows that turn out to be pure downloads without
    /// closing a blank popup that already has content written into it.
    var hasCommittedDocument = false

    /// A popup opened as about:blank may have content written into it by its
    /// opener before any navigation commits, so it must never be auto-closed.
    var startedAsBlankPopup = false

    /// For popup windows created by `window.open`, the opener's URL is a safe
    /// download source while the popup itself is still blank.
    var inheritedSourceURL: String?

    /// User agent reported by the page, reused for native downloads.
    var userAgent: String?

    var observations: [NSKeyValueObservation] = []

    init(webView: WKWebView) {
        self.webView = webView
    }

    func invalidate() {
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
    }
}
