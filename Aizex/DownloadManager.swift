import Foundation
import UniformTypeIdentifiers

enum DownloadOutcome {
    case success(fileURL: URL, filename: String, mimeType: String?)
    case loginRequired
    case certificateFailure
    case failure
    case cancelled
}

protocol DownloadManagerDelegate: AnyObject {
    func downloadManager(_ manager: DownloadManager, didFinish outcome: DownloadOutcome)
}

/// A port of the Android `FileDownloads` helper.
///
/// The Android version performs a manual HTTPS GET, follows up to five
/// redirects, rejects HTML login pages, does not exceed 200 MB and only sends
/// cookies to aizex.net. This class keeps the same rules and uses an ephemeral
/// URLSession so WebKit's cookie jar is never touched implicitly.
///
/// All methods and delegate callbacks run on the main thread: the URLSession is
/// created with `OperationQueue.main` as its delegate queue.
final class DownloadManager: NSObject {
    private static let maxBytes: Int64 = 200 * 1024 * 1024
    private static let maxRedirects = 5
    private static let downloadsDirectoryName = "AizexDownloads"

    weak var delegate: DownloadManagerDelegate?
    private var job: Job?

    var isDownloading: Bool { job != nil }

    private enum DownloadError: Error {
        case fileCreationFailed
    }

    private final class Job {
        let initialURL: URL
        let sourcePageURL: String
        let userAgent: String?
        let cookies: [HTTPCookie]
        var session: URLSession?
        var task: URLSessionDataTask?
        var directoryURL: URL?
        var fileURL: URL?
        var fileHandle: FileHandle?
        var filename: String?
        var mimeType: String?
        var redirectCount = 0
        var bytesReceived: Int64 = 0
        var isFinished = false

        init(url: URL, sourcePageURL: String, userAgent: String?, cookies: [HTTPCookie]) {
            self.initialURL = url
            self.sourcePageURL = sourcePageURL
            self.userAgent = userAgent
            self.cookies = cookies
        }
    }

    override init() {
        super.init()
        removeStaleDownloads()
    }

    deinit {
        job?.task?.cancel()
        job?.session?.invalidateAndCancel()
    }

    private func removeStaleDownloads() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(Self.downloadsDirectoryName, isDirectory: true)
        try? FileManager.default.removeItem(at: root)
    }

    /// Starts a GET download. Returns false if another download is already active.
    @discardableResult
    func start(url: URL, sourcePageURL: String, userAgent: String?, cookies: [HTTPCookie]) -> Bool {
        guard job == nil else { return false }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60 * 60 * 2

        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: OperationQueue.main)
        let request = makeRequest(url: url, sourcePageURL: sourcePageURL, userAgent: userAgent, cookies: cookies)
        let task = session.dataTask(with: request)

        let job = Job(url: url, sourcePageURL: sourcePageURL, userAgent: userAgent, cookies: cookies)
        job.session = session
        job.task = task
        self.job = job
        task.resume()
        return true
    }

    func cancel() {
        guard let job else { return }
        job.task?.cancel()
        finish(job, outcome: .cancelled)
    }

    private func makeRequest(url: URL, sourcePageURL: String, userAgent: String?, cookies: [HTTPCookie]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.httpShouldHandleCookies = false
        applyHeaders(to: &request, url: url, sourcePageURL: sourcePageURL, userAgent: userAgent, cookies: cookies)
        return request
    }

    private func applyHeaders(to request: inout URLRequest,
                              url: URL,
                              sourcePageURL: String,
                              userAgent: String?,
                              cookies: [HTTPCookie]) {
        if let userAgent, !userAgent.isEmpty {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        request.setValue(nil, forHTTPHeaderField: "Cookie")
        if SitePolicy.maySendDownloadCookies(source: sourcePageURL, destination: url),
           let header = Self.cookieHeader(from: cookies, for: url) {
            request.setValue(header, forHTTPHeaderField: "Cookie")
        }
    }

    private func finish(_ job: Job, outcome: DownloadOutcome) {
        guard !job.isFinished else { return }
        job.isFinished = true
        if self.job === job {
            self.job = nil
        }
        try? job.fileHandle?.close()
        job.fileHandle = nil

        if case .success = outcome {
            // Keep the temporary file until the export picker has finished.
        } else if let directory = job.directoryURL {
            try? FileManager.default.removeItem(at: directory)
        }

        job.session?.invalidateAndCancel()
        job.session = nil
        job.task = nil

        delegate?.downloadManager(self, didFinish: outcome)
    }

    // MARK: - Cookies

    private static func cookieHeader(from cookies: [HTTPCookie], for url: URL) -> String? {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        let scheme = url.scheme?.lowercased() ?? ""
        let path = url.path.isEmpty ? "/" : url.path
        let now = Date()

        let matching = cookies.filter { cookie in
            if let expires = cookie.expiresDate, expires <= now { return false }
            if cookie.isSecure && scheme != "https" { return false }

            let rawDomain = cookie.domain.lowercased()
            let domain = rawDomain.hasPrefix(".") ? String(rawDomain.dropFirst()) : rawDomain
            let hostMatches = host == domain || (rawDomain.hasPrefix(".") && host.hasSuffix("." + domain))
            guard hostMatches else { return false }

            let cookiePath = cookie.path.isEmpty ? "/" : cookie.path
            if cookiePath == "/" { return true }
            if path == cookiePath { return true }
            let prefix = cookiePath.hasSuffix("/") ? cookiePath : cookiePath + "/"
            return path.hasPrefix(prefix)
        }.sorted { $0.path.count > $1.path.count }

        guard !matching.isEmpty else { return nil }
        return matching.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    // MARK: - Filenames

    private static func suggestedFilename(response: HTTPURLResponse, fallbackURL: URL, mimeType: String?) -> String {
        var name = filenameFromContentDisposition(response.value(forHTTPHeaderField: "Content-Disposition")) ?? ""

        if name.isEmpty,
           let pathComponent = fallbackURL.pathComponents.last(where: { $0 != "/" && !$0.isEmpty }) {
            name = pathComponent
            if let decoded = name.removingPercentEncoding {
                name = decoded
            }
        }

        if name.isEmpty {
            name = "aizex-file"
        }
        if !name.contains("."),
           let mimeType,
           let fileExtension = UTType(mimeType: mimeType)?.preferredFilenameExtension,
           !fileExtension.isEmpty {
            name += "." + fileExtension
        }

        return sanitizeFilename(name)
    }

    private static func filenameFromContentDisposition(_ header: String?) -> String? {
        guard let header, !header.isEmpty else { return nil }

        var plain: String?
        var extended: String?

        for part in splitHeaderParameters(header) {
            guard let equalsIndex = part.firstIndex(of: "=") else { continue }
            let name = String(part[..<equalsIndex])
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            var value = String(part[part.index(after: equalsIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)

            switch name {
            case "filename*":
                if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                    value = String(value.dropFirst().dropLast())
                }
                if let decoded = decodeExtendedFilename(value), !decoded.isEmpty {
                    extended = decoded
                }
            case "filename":
                if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                    value = String(value.dropFirst().dropLast())
                    value = value.replacingOccurrences(of: "\\\"", with: "\"")
                    value = value.replacingOccurrences(of: "\\\\", with: "\\")
                }
                if !value.isEmpty {
                    plain = value
                }
            default:
                break
            }
        }

        return extended ?? plain
    }

    /// Handles RFC 5987 values such as `UTF-8''%E6%8A%A5%E5%91%8A.pdf`.
    private static func decodeExtendedFilename(_ value: String) -> String? {
        let pieces = value.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
        let encoded: String
        if pieces.count == 3 {
            encoded = String(pieces[2])
        } else {
            encoded = value
        }
        return encoded.removingPercentEncoding ?? encoded
    }

    /// Splits a header on semicolons while ignoring semicolons inside quotes.
    private static func splitHeaderParameters(_ header: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var inQuotes = false
        var escaped = false

        for character in header {
            if escaped {
                current.append(character)
                escaped = false
                continue
            }
            if character == "\\" && inQuotes {
                current.append(character)
                escaped = true
                continue
            }
            if character == "\"" {
                inQuotes.toggle()
                current.append(character)
                continue
            }
            if character == ";" && !inQuotes {
                parts.append(current)
                current = ""
                continue
            }
            current.append(character)
        }
        parts.append(current)
        return parts
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.controlCharacters)

        var output = ""
        for scalar in raw.unicodeScalars {
            output += forbidden.contains(scalar) ? "_" : String(scalar)
        }

        var cleaned = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            cleaned = "aizex-file"
        }
        if cleaned.count > 120 {
            cleaned = String(cleaned.prefix(120))
        }
        return cleaned.isEmpty ? "aizex-file" : cleaned
    }

    // MARK: - Errors

    private static func isCertificateError(_ error: NSError) -> Bool {
        guard error.domain == NSURLErrorDomain else { return false }
        switch URLError.Code(rawValue: error.code) {
        case .secureConnectionFailed,
             .serverCertificateHasBadDate,
             .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot,
             .serverCertificateNotYetValid,
             .clientCertificateRejected,
             .clientCertificateRequired:
            return true
        default:
            return false
        }
    }
}

extension DownloadManager: URLSessionDataDelegate {
    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let job = job, dataTask === job.task, let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }

        guard (200..<300).contains(http.statusCode) else {
            completionHandler(.cancel)
            finish(job, outcome: .failure)
            return
        }

        let mime = MimeType.normalized(http.mimeType)
        if mime == "text/html" || mime == "application/xhtml+xml" {
            // A successful "download" that is actually a login or error page.
            completionHandler(.cancel)
            finish(job, outcome: .loginRequired)
            return
        }

        if http.expectedContentLength > Self.maxBytes {
            completionHandler(.cancel)
            finish(job, outcome: .failure)
            return
        }

        let finalURL = http.url ?? job.initialURL
        let filename = Self.suggestedFilename(response: http, fallbackURL: finalURL, mimeType: mime)

        do {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent(Self.downloadsDirectoryName, isDirectory: true)
            let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

            let fileURL = directory.appendingPathComponent(filename)
            guard FileManager.default.createFile(atPath: fileURL.path, contents: nil) else {
                throw DownloadError.fileCreationFailed
            }
            let handle = try FileHandle(forWritingTo: fileURL)

            job.directoryURL = directory
            job.fileURL = fileURL
            job.fileHandle = handle
            job.filename = filename
            job.mimeType = mime
        } catch {
            completionHandler(.cancel)
            finish(job, outcome: .failure)
            return
        }

        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let job = job, dataTask === job.task else { return }
        guard let handle = job.fileHandle else {
            dataTask.cancel()
            finish(job, outcome: .failure)
            return
        }

        job.bytesReceived += Int64(data.count)
        if job.bytesReceived > Self.maxBytes {
            dataTask.cancel()
            finish(job, outcome: .failure)
            return
        }

        do {
            try handle.write(contentsOf: data)
        } catch {
            dataTask.cancel()
            finish(job, outcome: .failure)
        }
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let job = job, task === job.task else {
            completionHandler(nil)
            return
        }

        guard job.redirectCount < Self.maxRedirects,
              let targetString = request.url?.absoluteString,
              let target = SitePolicy.httpsURL(from: targetString) else {
            completionHandler(nil)
            finish(job, outcome: .failure)
            return
        }

        job.redirectCount += 1
        var redirected = request
        redirected.httpMethod = "GET"
        redirected.httpShouldHandleCookies = false
        applyHeaders(to: &redirected,
                     url: target.url,
                     sourcePageURL: job.sourcePageURL,
                     userAgent: job.userAgent,
                     cookies: job.cookies)
        completionHandler(redirected)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let job = job, task === job.task else { return }

        if let error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == URLError.Code.cancelled.rawValue {
                finish(job, outcome: .cancelled)
            } else if Self.isCertificateError(nsError) {
                finish(job, outcome: .certificateFailure)
            } else {
                finish(job, outcome: .failure)
            }
            return
        }

        guard let fileURL = job.fileURL, let filename = job.filename else {
            finish(job, outcome: .failure)
            return
        }
        finish(job, outcome: .success(fileURL: fileURL, filename: filename, mimeType: job.mimeType))
    }
}
