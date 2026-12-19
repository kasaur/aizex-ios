import Foundation
import WebKit

/// A direct port of the Android app's `SitePolicy`.
///
/// Only these hosts are allowed to render inside the app. Every other link must
/// be HTTPS and is handed to the system browser; non-HTTPS links are blocked.
enum SitePolicy {
    static let homeURLString = "https://aizex.net/"
    static let homeURL = URL(string: homeURLString)!

    static let internalHosts: Set<String> = [
        "aizex.net",
        "leopard-x.memofun.net"
    ]

    /// Cookies are only attached to downloads whose destination is one of these hosts.
    static let downloadCookieHosts: Set<String> = ["aizex.net"]

    struct HTTPSURL {
        let url: URL
        let host: String
    }

    /// Mirrors the Android validation: scheme is exactly HTTPS (case-insensitive),
    /// a host exists, there is no user info, and the port is either absent or 443.
    static func httpsURL(from string: String?) -> HTTPSURL? {
        guard let string,
              let components = URLComponents(string: string),
              let scheme = components.scheme?.lowercased(), scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.port == nil || components.port == 443,
              let url = components.url else {
            return nil
        }
        return HTTPSURL(url: url, host: host.lowercased())
    }

    static func host(of string: String?) -> String? {
        httpsURL(from: string)?.host
    }

    static func isInternal(_ string: String?) -> Bool {
        guard let host = host(of: string) else { return false }
        return internalHosts.contains(host)
    }

    /// A download may only carry cookies when it starts on an internal page and
    /// targets the aizex.net origin. Redirect hops are checked individually.
    static func maySendDownloadCookies(source: String, destination: URL) -> Bool {
        guard isInternal(source),
              let target = httpsURL(from: destination.absoluteString),
              downloadCookieHosts.contains(target.host) else {
            return false
        }
        return true
    }
}

enum MimeType {
    /// Lower-cases a MIME type and drops any parameters (such as `; charset=utf-8`).
    static func normalized(_ raw: String?) -> String? {
        guard let raw else { return nil }
        guard let first = raw.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first else {
            return nil
        }
        let value = String(first).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return nil }
        return value
    }
}

/// JavaScript restrictions that WebKit does not offer as a public per-site setting.
enum WebShield {
    /// The Android app rejects every geolocation request. iOS has no public
    /// per-site geolocation-denial callback before iOS 27, so the web API is
    /// replaced before any page script runs. This also keeps WebKit from
    /// reaching Core Location in normal operation, so Info.plist intentionally
    /// has no location usage description.
    static let geolocationDenialSource = """
    (function () {
      if (!navigator.geolocation) { return; }
      function deny(success, error) {
        if (typeof error === 'function') {
          setTimeout(function () {
            try {
              error({
                code: 1,
                message: 'Geolocation is disabled by Aizex.',
                PERMISSION_DENIED: 1,
                POSITION_UNAVAILABLE: 2,
                TIMEOUT: 3
              });
            } catch (e) {}
          }, 0);
        }
      }
      var stub = {
        getCurrentPosition: function (success, error, options) { deny(success, error); },
        watchPosition: function (success, error, options) { deny(success, error); return 0; },
        clearWatch: function () {}
      };

      // Replace the prototype accessor first so deleting an own property or
      // reading through Navigator.prototype cannot restore the native object.
      // A non-configurable property cannot be deleted or redefined by page
      // scripts that run after this document-start script.
      var locked = false;
      try {
        var proto = Object.getPrototypeOf(navigator);
        if (proto) {
          Object.defineProperty(proto, 'geolocation', {
            configurable: false,
            enumerable: true,
            get: function () { return stub; }
          });
          locked = true;
        }
      } catch (e) {}

      if (!locked) {
        try {
          Object.defineProperty(navigator, 'geolocation', {
            configurable: false,
            enumerable: true,
            get: function () { return stub; }
          });
          locked = true;
        } catch (e) {}
      }

      if (!locked) {
        try {
          navigator.geolocation.getCurrentPosition = function (success, error) { deny(success, error); };
          navigator.geolocation.watchPosition = function (success, error) { deny(success, error); return 0; };
          navigator.geolocation.clearWatch = function () {};
        } catch (ignored) {}
      }
    })();
    """

    static let geolocationDenialScript = WKUserScript(
        source: geolocationDenialSource,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false
    )
}
