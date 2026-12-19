import UIKit
import WebKit

/// Native iOS counterpart of the Android `MainActivity`: a compact browser shell
/// around WKWebView with the same site policy, toolbar, error panel, popup
/// windows, file uploads (system picker), downloads and site-data clearing.
final class WebShellViewController: UIViewController {
    // MARK: - State

    private var pages: [WebPage] = []
    private var isClearing = false
    private var rendererRecoveryInProgress = false
    private var isKeyboardVisible = false
    private var currentPage: WebPage? { pages.last }

    // MARK: - Download state

    private let downloads = DownloadManager()
    private var downloadFlowActive = false
    private var downloadAttemptID: UUID?
    private var pendingExportFileURL: URL?
    private var exportPicker: UIDocumentPickerViewController?
    private let downloadOverlay = DownloadProgressOverlay()

    // MARK: - Presentation queue

    /// WebKit dialogs and the export picker are presented one at a time. A new
    /// dialog can arrive while another modal (or the export picker) is on screen.
    private var pendingPresentations: [() -> Void] = []
    private var presentationRetryScheduled = false

    // MARK: - Views

    private let headerBackground = UIView()
    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let domainLabel = UILabel()
    private let menuButton = UIButton(type: .system)
    private let progressBar = LinearProgressBar()
    private let contentView = UIView()
    private let errorPanel = UIView()
    private let errorLabel = UILabel()
    private var retryButton: UIButton!
    private var browserButton: UIButton!
    private let toastView = ToastView()

    private var notificationObservers: [NSObjectProtocol] = []

    deinit {
        notificationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        downloads.delegate = nil
        downloads.cancel()
        if let fileURL = pendingExportFileURL {
            try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent())
        }
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .light
        view.backgroundColor = .white

        setupUI()
        setupErrorPanel()
        setupMenu()
        setupActions()
        observeNotifications()

        downloads.delegate = self
        downloadOverlay.onCancel = { [weak self] in self?.cancelDownloadFlow() }

        let page = createPage()
        page.webView.load(URLRequest(url: SitePolicy.homeURL))
        updateUI()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .darkContent }

    // MARK: - UI setup

    private func setupUI() {
        headerBackground.translatesAutoresizingMaskIntoConstraints = false
        headerBackground.backgroundColor = Theme.topBarBackground
        view.addSubview(headerBackground)

        topBar.translatesAutoresizingMaskIntoConstraints = false
        headerBackground.addSubview(topBar)

        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.tintColor = Theme.ink
        backButton.setImage(UIImage(systemName: "chevron.left",
                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)),
                            for: .normal)
        backButton.accessibilityLabel = "返回"
        topBar.addSubview(backButton)

        domainLabel.translatesAutoresizingMaskIntoConstraints = false
        domainLabel.font = .systemFont(ofSize: 15)
        domainLabel.textColor = Theme.ink
        domainLabel.numberOfLines = 2
        domainLabel.lineBreakMode = .byTruncatingTail
        domainLabel.text = "aizex.net"
        topBar.addSubview(domainLabel)

        menuButton.translatesAutoresizingMaskIntoConstraints = false
        menuButton.tintColor = Theme.ink
        menuButton.setImage(UIImage(systemName: "ellipsis",
                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)),
                            for: .normal)
        menuButton.accessibilityLabel = "更多菜单"
        menuButton.showsMenuAsPrimaryAction = true
        topBar.addSubview(menuButton)

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.isHidden = true
        headerBackground.addSubview(progressBar)

        contentView.translatesAutoresizingMaskIntoConstraints = false
        contentView.backgroundColor = .white
        view.addSubview(contentView)

        errorPanel.translatesAutoresizingMaskIntoConstraints = false
        errorPanel.backgroundColor = .white
        errorPanel.isHidden = true
        contentView.addSubview(errorPanel)

        downloadOverlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(downloadOverlay)

        toastView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toastView)

        NSLayoutConstraint.activate([
            headerBackground.topAnchor.constraint(equalTo: view.topAnchor),
            headerBackground.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerBackground.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 52),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.topAnchor.constraint(equalTo: topBar.topAnchor),
            backButton.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 52),

            menuButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            menuButton.topAnchor.constraint(equalTo: topBar.topAnchor),
            menuButton.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),
            menuButton.widthAnchor.constraint(equalToConstant: 52),

            domainLabel.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 4),
            domainLabel.trailingAnchor.constraint(equalTo: menuButton.leadingAnchor, constant: -4),
            domainLabel.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            domainLabel.topAnchor.constraint(greaterThanOrEqualTo: topBar.topAnchor, constant: 2),
            domainLabel.bottomAnchor.constraint(lessThanOrEqualTo: topBar.bottomAnchor, constant: -2),

            progressBar.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            progressBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: 2),
            headerBackground.bottomAnchor.constraint(equalTo: progressBar.bottomAnchor),

            contentView.topAnchor.constraint(equalTo: headerBackground.bottomAnchor),
            contentView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),

            errorPanel.topAnchor.constraint(equalTo: contentView.topAnchor),
            errorPanel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            errorPanel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            errorPanel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            downloadOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            downloadOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            downloadOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            downloadOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            toastView.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            toastView.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            toastView.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            toastView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -16)
        ])
    }

    private func setupErrorPanel() {
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        errorLabel.font = .preferredFont(forTextStyle: .body)
        errorLabel.adjustsFontForContentSizeCategory = true
        errorLabel.textColor = Theme.ink
        errorLabel.textAlignment = .center
        errorLabel.numberOfLines = 0

        retryButton = makeCapsuleButton(title: "重试", filled: true)
        retryButton.accessibilityHint = "重新加载当前页面"
        retryButton.addAction(UIAction { [weak self] _ in
            self?.reloadCurrentPage()
        }, for: .touchUpInside)

        browserButton = makeCapsuleButton(title: "在浏览器中打开", filled: false)
        browserButton.accessibilityHint = "使用系统浏览器打开"
        browserButton.addAction(UIAction { [weak self] _ in
            self?.openCurrentPageInBrowser()
        }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [errorLabel, retryButton, browserButton])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 12
        errorPanel.addSubview(stack)

        let preferredWidth = stack.widthAnchor.constraint(equalTo: errorPanel.widthAnchor, constant: -56)
        preferredWidth.priority = .defaultHigh

        let topSpacing = stack.topAnchor.constraint(greaterThanOrEqualTo: errorPanel.topAnchor, constant: 24)
        topSpacing.priority = .defaultHigh
        let bottomSpacing = stack.bottomAnchor.constraint(lessThanOrEqualTo: errorPanel.bottomAnchor, constant: -24)
        bottomSpacing.priority = .defaultHigh

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: errorPanel.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: errorPanel.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: errorPanel.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: errorPanel.trailingAnchor, constant: -28),
            topSpacing,
            bottomSpacing,
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            preferredWidth,
            retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            browserButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
    }

    private func makeCapsuleButton(title: String, filled: Bool) -> UIButton {
        var configuration: UIButton.Configuration = filled ? .filled() : .tinted()
        configuration.title = title
        configuration.baseBackgroundColor = Theme.accent
        configuration.baseForegroundColor = filled ? .white : Theme.accent
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20)
        configuration.titleLineBreakMode = .byWordWrapping
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.systemFont(ofSize: 16, weight: .medium)
            return outgoing
        }
        let button = UIButton(configuration: configuration)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    private func setupMenu() {
        let home = UIAction(title: "首页") { [weak self] _ in
            self?.goHome()
        }
        let reload = UIAction(title: "刷新") { [weak self] _ in
            self?.reloadCurrentPage()
        }
        let browser = UIAction(title: "在浏览器中打开") { [weak self] _ in
            self?.openCurrentPageInBrowser()
        }
        let clear = UIAction(title: "清除站点数据", attributes: .destructive) { [weak self] _ in
            self?.confirmClearSiteData()
        }
        let about = UIAction(title: "关于与版本") { [weak self] _ in
            self?.showAbout()
        }
        menuButton.menu = UIMenu(children: [home, reload, browser, clear, about])
        menuButton.showsMenuAsPrimaryAction = true
    }

    private func setupActions() {
        backButton.addAction(UIAction { [weak self] _ in
            self?.goBack()
        }, for: .touchUpInside)
    }

    private func observeNotifications() {
        let center = NotificationCenter.default
        notificationObservers.append(center.addObserver(forName: UIResponder.keyboardWillShowNotification,
                                                        object: nil,
                                                        queue: .main) { [weak self] _ in
            self?.isKeyboardVisible = true
            self?.updateUI()
        })
        notificationObservers.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification,
                                                        object: nil,
                                                        queue: .main) { [weak self] _ in
            self?.isKeyboardVisible = false
            self?.updateUI()
        })
        notificationObservers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                        object: nil,
                                                        queue: .main) { [weak self] _ in
            self?.drainPresentationQueue()
        })
    }

    // MARK: - Web views

    private func makeWebViewConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.default()
        applyWebViewSettings(to: configuration)
        return configuration
    }

    private func applyWebViewSettings(to configuration: WKWebViewConfiguration) {
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isFraudulentWebsiteWarningEnabled = true
        configuration.upgradeKnownHostsToHTTPS = false
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = .all

        let controller = configuration.userContentController
        if !controller.userScripts.contains(where: { $0.source == WebShield.geolocationDenialSource }) {
            controller.addUserScript(WebShield.geolocationDenialScript)
        }
    }

    private func configureWebView(_ webView: WKWebView) {
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = false
        webView.backgroundColor = .white
        webView.isOpaque = true
        webView.scrollView.backgroundColor = .white
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .onDrag
    }

    private func observe(_ page: WebPage) {
        let webView = page.webView
        page.observations = [
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
                self?.scheduleUIUpdate()
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
                self?.scheduleUIUpdate()
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                self?.scheduleUIUpdate()
            },
            webView.observe(\.url, options: [.new]) { [weak self] _, _ in
                self?.scheduleUIUpdate()
            }
        ]
    }

    private func scheduleUIUpdate() {
        if Thread.isMainThread {
            updateUI()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.updateUI()
            }
        }
    }

    @discardableResult
    private func createPage(configuration: WKWebViewConfiguration? = nil) -> WebPage {
        let resolvedConfiguration = configuration ?? makeWebViewConfiguration()
        applyWebViewSettings(to: resolvedConfiguration)

        let webView = WKWebView(frame: .zero, configuration: resolvedConfiguration)
        let page = WebPage(webView: webView)
        configureWebView(webView)
        pages.append(page)
        observe(page)

        contentView.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: contentView.topAnchor),
            webView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
        contentView.bringSubviewToFront(errorPanel)
        updateUI()
        return page
    }

    private func page(for webView: WKWebView) -> WebPage? {
        pages.first(where: { $0.webView === webView })
    }

    private func closePages(from index: Int) {
        guard index >= 0 else { return }
        while pages.count > index {
            let page = pages.removeLast()
            page.invalidate()
            page.webView.removeFromSuperview()
        }
        updateUI()
    }

    private func removePage(_ page: WebPage) {
        guard let index = pages.firstIndex(where: { $0 === page }) else { return }
        pages.remove(at: index)
        page.invalidate()
        page.webView.removeFromSuperview()
        updateUI()
    }

    // MARK: - UI state

    private func updateUI() {
        let current = currentPage

        for page in pages {
            let shouldShow = (page === current) && (page.failure == nil)
            page.webView.isHidden = !shouldShow
        }

        if let failure = current?.failure {
            errorLabel.text = failure
            errorPanel.isHidden = false
            contentView.bringSubviewToFront(errorPanel)
        } else {
            errorPanel.isHidden = true
        }

        let prefix = pages.count > 1 ? "子窗口 · " : ""
        let titleText = prefix + displayHost(for: current)
        domainLabel.text = titleText
        domainLabel.accessibilityLabel = "当前域名：\(titleText)"

        let progress = current?.webView.estimatedProgress ?? 0
        let shouldShowProgress: Bool
        if let current, current.failure == nil, current.webView.isLoading, progress < 1 {
            shouldShowProgress = true
        } else {
            shouldShowProgress = false
        }
        progressBar.isHidden = !shouldShowProgress
        progressBar.setProgress(Float(progress))

        backButton.isEnabled = !isClearing
            && (isKeyboardVisible || pages.count > 1 || (current?.webView.canGoBack ?? false))
        menuButton.isEnabled = !isClearing

        let gesturesEnabled = pages.count == 1
        for page in pages where page.webView.allowsBackForwardNavigationGestures != gesturesEnabled {
            page.webView.allowsBackForwardNavigationGestures = gesturesEnabled
        }
    }

    private func internalURLString(for page: WebPage) -> String? {
        if page.failure != nil {
            if let last = page.lastKnownURL, SitePolicy.isInternal(last) { return last }
            if let current = page.webView.url?.absoluteString, SitePolicy.isInternal(current) { return current }
            return nil
        }
        if let current = page.webView.url?.absoluteString, SitePolicy.isInternal(current) { return current }
        if let pending = page.pendingURL, SitePolicy.isInternal(pending) { return pending }
        if let last = page.lastKnownURL, SitePolicy.isInternal(last) { return last }
        return nil
    }

    private func displayHost(for page: WebPage?) -> String {
        guard let page,
              let urlString = internalURLString(for: page),
              let host = SitePolicy.host(of: urlString) else {
            return "aizex.net"
        }
        return host
    }

    private func sourceURLString(for page: WebPage) -> String {
        if let current = internalURLString(for: page) {
            return current
        }
        if let inherited = page.inheritedSourceURL, SitePolicy.isInternal(inherited) {
            return inherited
        }
        return ""
    }

    // MARK: - Navigation actions

    private func goBack() {
        guard !isClearing else { return }

        if isKeyboardVisible {
            currentPage?.webView.endEditing(true)
            view.endEditing(true)
            return
        }

        if pages.count > 1 {
            closePages(from: pages.count - 1)
            return
        }

        guard let page = currentPage, page.webView.canGoBack else { return }
        page.failure = nil
        page.webView.goBack()
        updateUI()
    }

    private func goHome() {
        guard !isClearing else { return }
        if pages.count > 1 {
            closePages(from: 1)
        }
        let page = pages.first ?? createPage()
        page.failure = nil
        page.pendingURL = nil
        page.webView.load(URLRequest(url: SitePolicy.homeURL))
        updateUI()
    }

    private func reloadCurrentPage() {
        guard !isClearing else { return }
        guard let page = currentPage else {
            let newPage = createPage()
            newPage.webView.load(URLRequest(url: SitePolicy.homeURL))
            return
        }

        let destinationString = internalURLString(for: page)
        page.failure = nil
        page.pendingURL = nil
        let destination = destinationString.flatMap { URL(string: $0) } ?? SitePolicy.homeURL
        page.webView.load(URLRequest(url: destination))
        updateUI()
    }

    private func openCurrentPageInBrowser() {
        guard !isClearing else { return }
        let urlString = currentPage.flatMap { internalURLString(for: $0) } ?? SitePolicy.homeURLString
        openInSystemBrowser(urlString)
    }

    private func openInSystemBrowser(_ urlString: String) {
        guard let target = SitePolicy.httpsURL(from: urlString) else {
            toast("此链接无法使用安全浏览器打开。")
            return
        }
        UIApplication.shared.open(target.url, options: [:]) { [weak self] success in
            guard !success else { return }
            DispatchQueue.main.async {
                self?.toast("没有可用的系统浏览器。")
            }
        }
    }

    /// Mirrors `MainActivity.routeNavigation`. Returns true when the navigation
    /// was intercepted and must not load inside the app.
    @discardableResult
    private func routeNavigation(page: WebPage, to urlString: String) -> Bool {
        if isClearing { return true }
        if SitePolicy.isInternal(urlString) { return false }

        let pageIndex = pages.firstIndex(where: { $0 === page })
        if urlString == "about:blank", let pageIndex, pageIndex > 0 {
            return false
        }

        handleNonInternalURL(urlString, pageIndex: pageIndex)
        return true
    }

    private func handleNonInternalURL(_ urlString: String, pageIndex: Int?) {
        if urlString.hasPrefix("blob:") || urlString.hasPrefix("data:") {
            toast("首版暂不支持打开网页生成的 blob/data 文件，请在浏览器中重新生成。")
        } else if SitePolicy.httpsURL(from: urlString) != nil {
            openInSystemBrowser(urlString)
        } else {
            toast("已阻止非 HTTPS 或不受支持的链接。")
        }

        guard let pageIndex, pageIndex > 0, pageIndex < pages.count else { return }
        let closingPage = pages[pageIndex]
        DispatchQueue.main.async { [weak self, weak closingPage] in
            guard let self, let closingPage else { return }
            guard let index = self.pages.firstIndex(where: { $0 === closingPage }), index > 0 else { return }
            self.closePages(from: index)
        }
    }

    private func fail(_ page: WebPage, message: String) {
        page.failure = message
        page.pendingURL = nil
        updateUI()
    }

    // MARK: - Download flow

    /// Mirrors `FileDownloads.offer` plus the UI part of MainActivity's dialog.
    private func offerDownload(urlString: String, sourcePageURL: String, initiator: WKWebView?) {
        guard !isClearing, SitePolicy.isInternal(sourcePageURL) else { return }

        if urlString.hasPrefix("blob:") || urlString.hasPrefix("data:") {
            toast("首版暂不支持网页生成的 blob/data 文件，请在浏览器中进入同一服务后重新生成和下载。浏览器需单独登录。")
            return
        }

        guard let target = SitePolicy.httpsURL(from: urlString) else {
            toast("下载已停止：仅支持有效的 HTTPS 文件地址。")
            return
        }

        guard !downloadFlowActive else {
            toast("请先完成或取消当前下载。")
            return
        }

        downloadFlowActive = true
        let attemptID = UUID()
        downloadAttemptID = attemptID
        downloadOverlay.show()

        let initiatorPage = initiator.flatMap { page(for: $0) }
        let userAgent = initiatorPage?.userAgent ?? pages.compactMap { $0.userAgent }.first

        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
            DispatchQueue.main.async {
                guard let self, self.downloadAttemptID == attemptID, self.downloadFlowActive else { return }

                let started = self.downloads.start(url: target.url,
                                                   sourcePageURL: sourcePageURL,
                                                   userAgent: userAgent,
                                                   cookies: cookies)
                if !started {
                    self.downloadOverlay.hide()
                    self.downloadAttemptID = nil
                    self.downloadFlowActive = false
                    self.toast("请先完成或取消当前下载。")
                    self.drainPresentationQueue()
                }
            }
        }
    }

    private func cancelDownloadFlow() {
        guard downloadFlowActive else { return }
        if downloads.isDownloading {
            downloads.cancel()
            return
        }

        // Cancelled while the cookie snapshot is still being fetched.
        downloadAttemptID = nil
        downloadFlowActive = false
        downloadOverlay.hide()
        toast("下载已取消。")
        DispatchQueue.main.async { [weak self] in
            self?.drainPresentationQueue()
        }
    }

    private func handleDownloadOutcome(_ outcome: DownloadOutcome) {
        downloadAttemptID = nil

        switch outcome {
        case .success(let fileURL, _, _):
            downloadOverlay.hide()
            pendingExportFileURL = fileURL
            downloadFlowActive = true
            enqueuePresentation { [weak self] in
                self?.presentExportPicker()
            }

        case .cancelled:
            downloadOverlay.hide()
            downloadFlowActive = false
            toast("下载已取消。")
            schedulePresentationDrain()

        case .loginRequired:
            downloadOverlay.hide()
            downloadFlowActive = false
            toast("下载返回了网页，可能需要重新登录，或该文件使用了暂不支持的下载方式。")
            schedulePresentationDrain()

        case .certificateFailure:
            downloadOverlay.hide()
            downloadFlowActive = false
            toast("下载的安全连接或证书校验失败，已停止。")
            schedulePresentationDrain()

        case .failure:
            downloadOverlay.hide()
            downloadFlowActive = false
            toast("下载失败。请检查网络和登录状态，或在浏览器中下载；首版仅支持不超过 200 MB 的 HTTPS GET 文件。")
            schedulePresentationDrain()
        }
    }

    private func presentExportPicker() {
        guard let fileURL = pendingExportFileURL, !isClearing else {
            if let fileURL = pendingExportFileURL {
                try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent())
            }
            pendingExportFileURL = nil
            downloadFlowActive = false
            schedulePresentationDrain()
            return
        }

        let picker = UIDocumentPickerViewController(forExporting: [fileURL], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        exportPicker = picker
        present(picker, animated: true) { [weak self, weak picker] in
            picker?.presentationController?.delegate = self
        }
    }

    private func finishExport(saved: Bool) {
        guard exportPicker != nil else { return }
        exportPicker = nil
        downloadFlowActive = false

        if let fileURL = pendingExportFileURL {
            try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent())
        }
        pendingExportFileURL = nil

        toast(saved ? "文件已保存到你选择的位置。" : "已取消保存。")
        schedulePresentationDrain()
    }

    private func schedulePresentationDrain() {
        DispatchQueue.main.async { [weak self] in
            self?.drainPresentationQueue()
        }
    }

    /// Cancels any active download without showing the usual cancel toast.
    /// The caller is responsible for all UI resets (used by clear-site-data).
    private func abortDownloadFlow() {
        downloadAttemptID = nil
        if downloads.isDownloading {
            downloads.cancel()
        }
        downloadOverlay.hide()
        if let fileURL = pendingExportFileURL {
            try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent())
        }
        pendingExportFileURL = nil
        downloadFlowActive = false
    }

    // MARK: - Site data

    private func confirmClearSiteData() {
        guard !isClearing else { return }

        let cancel = UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in
            self?.schedulePresentationDrain()
        }
        let confirm = UIAlertAction(title: "清除并退出登录", style: .destructive) { [weak self] _ in
            self?.clearSiteData()
            self?.schedulePresentationDrain()
        }
        presentAlert(title: "清除站点数据？",
                     message: "这会退出登录，并删除此 App 内所有网页的 Cookie、缓存、网页存储和历史记录。浏览器的数据不受影响。",
                     actions: [cancel, confirm])
    }

    private func clearSiteData() {
        guard !isClearing else { return }
        isClearing = true

        // `abortDownloadFlow` may synchronously notify the delegate. Setting
        // isClearing first makes that notification skip its usual toast.
        abortDownloadFlow()
        closePages(from: 0)
        // Queued JS dialogs and the export picker belong to the pages that were
        // just destroyed; do not present them after the clear finishes.
        pendingPresentations.removeAll()

        let dataStore = WKWebsiteDataStore.default()
        dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                HTTPCookieStorage.shared.removeCookies(since: .distantPast)
                URLCache.shared.removeAllCachedResponses()

                let cookieStore = dataStore.httpCookieStore
                cookieStore.getAllCookies { [weak self] cookies in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        guard !cookies.isEmpty else {
                            self.finishClearSiteData()
                            return
                        }
                        let group = DispatchGroup()
                        cookies.forEach { cookie in
                            group.enter()
                            cookieStore.delete(cookie) {
                                group.leave()
                            }
                        }
                        group.notify(queue: .main) { [weak self] in
                            self?.finishClearSiteData()
                        }
                    }
                }
            }
        }
    }

    private func finishClearSiteData() {
        isClearing = false
        let page = createPage()
        page.webView.load(URLRequest(url: SitePolicy.homeURL))
        toast("站点数据已清除。")
        schedulePresentationDrain()
    }

    // MARK: - About

    private func showAbout() {
        guard !isClearing else { return }

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.2"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "3"
        let message = """
        个人网页客户端 · 版本代码 \(build)
        入口：https://aizex.net/

        支持在 App 内打开你确认的 Web 服务 leopard-x.memofun.net。使用网站原有账号和服务。浏览器与 App 的登录状态互相独立；第三方授权仍需真机验证。

        支持系统文件选择和不超过 200 MB 的 HTTPS GET 下载；blob/data、POST、额外 Token 请求头下载暂不支持。网页的实时相机、麦克风和定位接口不开放；文件上传使用系统选择器，可能提供拍照或相册入口。
        """

        let acknowledge = UIAlertAction(title: "知道了", style: .default) { [weak self] _ in
            self?.schedulePresentationDrain()
        }
        presentAlert(title: "Aizex \(version)", message: message, actions: [acknowledge])
    }

    // MARK: - Presentation queue

    private func enqueuePresentation(_ task: @escaping () -> Void) {
        pendingPresentations.append(task)
        drainPresentationQueue()
    }

    /// Presents queued tasks one at a time. While another controller is on
    /// screen, or the window is temporarily unavailable, a single retry is
    /// scheduled. Every alert action, picker callback and the scene becoming
    /// active also call this method, so work resumes as soon as possible.
    private func drainPresentationQueue() {
        guard !pendingPresentations.isEmpty else { return }
        guard let view = viewIfLoaded, view.window != nil else {
            schedulePresentationRetry()
            return
        }
        guard presentedViewController == nil,
              transitionCoordinator == nil,
              !isBeingDismissed,
              !isMovingFromParent else {
            schedulePresentationRetry()
            return
        }

        let task = pendingPresentations.removeFirst()
        task()
    }

    private func schedulePresentationRetry() {
        guard !presentationRetryScheduled else { return }
        presentationRetryScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.presentationRetryScheduled = false
            self.drainPresentationQueue()
        }
    }

    private func presentAlert(title: String, message: String, actions: [UIAlertAction]) {
        enqueuePresentation { [weak self] in
            guard let self, self.presentedViewController == nil, self.viewIfLoaded?.window != nil else {
                self?.schedulePresentationDrain()
                return
            }
            let alert = UIAlertController(title: title.isEmpty ? nil : title,
                                          message: message.isEmpty ? nil : message,
                                          preferredStyle: .alert)
            actions.forEach { alert.addAction($0) }
            self.present(alert, animated: true)
        }
    }

    private func presentJavaScriptAlert(message: String, completion: @escaping () -> Void) {
        enqueuePresentation { [weak self] in
            guard let self, self.presentedViewController == nil, self.viewIfLoaded?.window != nil else {
                completion()
                self?.schedulePresentationDrain()
                return
            }
            let alert = UIAlertController(title: nil,
                                          message: message.isEmpty ? " " : message,
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak self] _ in
                completion()
                self?.schedulePresentationDrain()
            })
            self.present(alert, animated: true)
        }
    }

    private func presentJavaScriptConfirm(message: String, completion: @escaping (Bool) -> Void) {
        enqueuePresentation { [weak self] in
            guard let self, self.presentedViewController == nil, self.viewIfLoaded?.window != nil else {
                completion(false)
                self?.schedulePresentationDrain()
                return
            }
            let alert = UIAlertController(title: message.isEmpty ? " " : message,
                                          message: nil,
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in
                completion(false)
                self?.schedulePresentationDrain()
            })
            alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak self] _ in
                completion(true)
                self?.schedulePresentationDrain()
            })
            self.present(alert, animated: true)
        }
    }

    private func presentJavaScriptPrompt(prompt: String,
                                         defaultText: String?,
                                         completion: @escaping (String?) -> Void) {
        enqueuePresentation { [weak self] in
            guard let self, self.presentedViewController == nil, self.viewIfLoaded?.window != nil else {
                completion(nil)
                self?.schedulePresentationDrain()
                return
            }
            let alert = UIAlertController(title: prompt.isEmpty ? " " : prompt,
                                          message: nil,
                                          preferredStyle: .alert)
            alert.addTextField { field in
                field.text = defaultText
                field.autocapitalizationType = .none
                field.autocorrectionType = .no
                field.clearButtonMode = .whileEditing
            }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in
                completion(nil)
                self?.schedulePresentationDrain()
            })
            alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak self, weak alert] _ in
                completion(alert?.textFields?.first?.text ?? defaultText ?? "")
                self?.schedulePresentationDrain()
            })
            self.present(alert, animated: true)
        }
    }

    // MARK: - Toast

    private func toast(_ message: String) {
        if Thread.isMainThread {
            toastView.show(message)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.toastView.show(message)
            }
        }
    }

    // MARK: - Navigation helpers

    private func handleNavigationFailure(_ error: Error, webView: WKWebView) {
        guard let page = page(for: webView) else { return }
        let nsError = error as NSError

        if nsError.domain == NSURLErrorDomain && nsError.code == URLError.Code.cancelled.rawValue {
            return
        }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            return
        }

        let failingURLString = (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.absoluteString
            ?? (nsError.userInfo[NSURLErrorFailingURLStringErrorKey] as? String)
            ?? webView.url?.absoluteString
            ?? page.pendingURL
        if let failingURLString, SitePolicy.isInternal(failingURLString) {
            page.lastKnownURL = failingURLString
        }

        fail(page, message: failureMessage(for: nsError))
    }

    private func failureMessage(for error: NSError) -> String {
        let genericMessage = "页面加载失败，请重试或在浏览器中打开。"
        guard error.domain == NSURLErrorDomain else {
            return genericMessage
        }

        switch URLError.Code(rawValue: error.code) {
        case .secureConnectionFailed,
             .serverCertificateHasBadDate,
             .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot,
             .serverCertificateNotYetValid,
             .clientCertificateRejected,
             .clientCertificateRequired:
            return "安全连接失败，已停止加载。请检查系统时间或联系网站。"
        case .timedOut,
             .cannotFindHost,
             .cannotConnectToHost,
             .networkConnectionLost,
             .dnsLookupFailed,
             .notConnectedToInternet,
             .internationalRoamingOff,
             .dataNotAllowed:
            return "无法连接网站。请检查网络后重试。"
        default:
            return genericMessage
        }
    }

    private static func hasAttachmentDisposition(_ response: HTTPURLResponse?) -> Bool {
        guard let rawValue = response?.value(forHTTPHeaderField: "Content-Disposition") else {
            return false
        }
        guard let first = rawValue.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first else {
            return false
        }
        let disposition = String(first).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return disposition == "attachment"
    }

    /// MIME types that WKWebView can show inline. Anything else (other than
    /// HTML/XHTML, which is handled as a web page) is downloaded, because the
    /// Android WebView would have handed it to its DownloadListener.
    private func shouldTreatResponseAsDownload(mime: String?) -> Bool {
        guard let mime else { return false }
        if mime.hasPrefix("text/") || mime.hasPrefix("image/") || mime.hasPrefix("video/") || mime.hasPrefix("audio/") {
            return false
        }
        switch mime {
        case "application/xhtml+xml",
             "application/xml",
             "application/json",
             "application/javascript",
             "application/x-javascript",
             "application/ecmascript",
             "application/rss+xml",
             "application/atom+xml":
            return false
        default:
            return true
        }
    }

    private func closeEmptyPopupIfNeeded(_ page: WebPage) {
        guard let index = pages.firstIndex(where: { $0 === page }),
              index > 0,
              !page.hasCommittedDocument,
              !page.startedAsBlankPopup else {
            return
        }
        DispatchQueue.main.async { [weak self, weak page] in
            guard let self, let page else { return }
            guard let index = self.pages.firstIndex(where: { $0 === page }),
                  index > 0,
                  !page.hasCommittedDocument,
                  !page.startedAsBlankPopup else {
                return
            }
            self.removePage(page)
        }
    }
}

// MARK: - WKNavigationDelegate

extension WebShellViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let page = page(for: webView) else {
            decisionHandler(.cancel)
            return
        }
        if isClearing {
            decisionHandler(.cancel)
            return
        }

        // A new window request (window.open / target="_blank"). WKUIDelegate's
        // createWebViewWith... makes the final allow/deny decision and routes
        // external targets to Safari.
        guard let targetFrame = navigationAction.targetFrame else {
            decisionHandler(.allow)
            return
        }

        let urlString = navigationAction.request.url?.absoluteString ?? ""

        if targetFrame.isMainFrame {
            // Route before checking for a download: external "download" links
            // follow the same external-link policy as every other external URL.
            if routeNavigation(page: page, to: urlString) {
                decisionHandler(.cancel)
                return
            }

            if navigationAction.shouldPerformDownload {
                page.pendingURL = nil
                offerDownload(urlString: urlString,
                              sourcePageURL: sourceURLString(for: page),
                              initiator: webView)
                closeEmptyPopupIfNeeded(page)
                updateUI()
                decisionHandler(.cancel)
                return
            }

            page.pendingURL = urlString
            updateUI()
            decisionHandler(.allow)
            return
        }

        // Iframes are not subject to the Android WebViewClient restriction, but
        // a frame-initiated download is still handed to the download manager.
        if navigationAction.shouldPerformDownload {
            offerDownload(urlString: urlString,
                          sourcePageURL: sourceURLString(for: page),
                          initiator: webView)
            decisionHandler(.cancel)
            return
        }

        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard let page = page(for: webView) else {
            decisionHandler(.cancel)
            return
        }
        if isClearing {
            decisionHandler(.cancel)
            return
        }

        let isMainFrame = navigationResponse.isForMainFrame
        let finalURLString = navigationResponse.response.url?.absoluteString ?? ""
        let httpResponse = navigationResponse.response as? HTTPURLResponse
        let mime = MimeType.normalized(httpResponse?.mimeType)
        let isHTTPError = isMainFrame && (httpResponse?.statusCode ?? 0) >= 400
        let isDownload = !isHTTPError
            && (Self.hasAttachmentDisposition(httpResponse)
                || (isMainFrame && shouldTreatResponseAsDownload(mime: mime)))

        if isDownload {
            if isMainFrame {
                page.pendingURL = nil
                updateUI()
            }
            offerDownload(urlString: finalURLString,
                          sourcePageURL: sourceURLString(for: page),
                          initiator: webView)
            if isMainFrame {
                closeEmptyPopupIfNeeded(page)
            }
            decisionHandler(.cancel)
            return
        }

        guard isMainFrame else {
            decisionHandler(.allow)
            return
        }

        guard !finalURLString.isEmpty else {
            decisionHandler(.allow)
            return
        }

        if routeNavigation(page: page, to: finalURLString) {
            page.pendingURL = nil
            updateUI()
            decisionHandler(.cancel)
            return
        }

        page.pendingURL = finalURLString

        if let http = navigationResponse.response as? HTTPURLResponse, http.statusCode >= 400 {
            page.lastKnownURL = finalURLString
            fail(page, message: "网站返回 HTTP \(http.statusCode)。请稍后重试。")
            decisionHandler(.cancel)
            return
        }

        updateUI()
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard let page = page(for: webView) else { return }
        page.failure = nil
        if let url = webView.url?.absoluteString, SitePolicy.isInternal(url) {
            page.pendingURL = url
        }
        updateUI()
    }

    func webView(_ webView: WKWebView,
                 didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        guard let page = page(for: webView) else { return }
        if let url = webView.url?.absoluteString, SitePolicy.isInternal(url) {
            page.pendingURL = url
            updateUI()
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let page = page(for: webView) else { return }
        page.hasCommittedDocument = true
        if let url = webView.url?.absoluteString, SitePolicy.isInternal(url) {
            page.lastKnownURL = url
            page.pendingURL = url
        }
        page.failure = nil
        updateUI()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let page = page(for: webView) else { return }
        page.hasCommittedDocument = true
        if let url = webView.url?.absoluteString, SitePolicy.isInternal(url) {
            page.lastKnownURL = url
            page.pendingURL = url
        }
        page.failure = nil
        updateUI()

        if page.userAgent == nil {
            webView.evaluateJavaScript("navigator.userAgent") { [weak page] value, _ in
                guard let page, let userAgent = value as? String, !userAgent.isEmpty else { return }
                page.userAgent = userAgent
            }
        }
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        handleNavigationFailure(error, webView: webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(error, webView: webView)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard !rendererRecoveryInProgress, !isClearing, page(for: webView) != nil else { return }
        rendererRecoveryInProgress = true

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard !self.isClearing else {
                self.rendererRecoveryInProgress = false
                return
            }
            self.closePages(from: 0)
            let page = self.createPage()
            self.fail(page, message: "网页进程已停止。请重试，正在进行的网页任务可能已中断。")
            self.rendererRecoveryInProgress = false
        }
    }
}

// MARK: - WKUIDelegate

extension WebShellViewController: WKUIDelegate {
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let opener = page(for: webView) else { return nil }
        guard !isClearing,
              SitePolicy.isInternal(webView.url?.absoluteString),
              pages.count < 4 else {
            toast("已阻止非点击触发的弹窗，或窗口数量已达上限。")
            return nil
        }

        let targetString = navigationAction.request.url?.absoluteString ?? ""

        if !targetString.isEmpty, targetString != "about:blank", !SitePolicy.isInternal(targetString) {
            handleNonInternalURL(targetString, pageIndex: nil)
            return nil
        }

        if navigationAction.shouldPerformDownload, SitePolicy.isInternal(targetString) {
            offerDownload(urlString: targetString,
                          sourcePageURL: sourceURLString(for: opener),
                          initiator: webView)
            return nil
        }

        let inheritedSource = sourceURLString(for: opener)
        let newPage = createPage(configuration: configuration)
        newPage.inheritedSourceURL = SitePolicy.isInternal(inheritedSource) ? inheritedSource : nil
        if targetString.isEmpty || targetString == "about:blank" {
            newPage.startedAsBlankPopup = true
        }
        return newPage.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        guard let index = pages.firstIndex(where: { $0.webView === webView }), index > 0 else { return }
        closePages(from: index)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        presentJavaScriptAlert(message: message, completion: completionHandler)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        presentJavaScriptConfirm(message: message, completion: completionHandler)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        presentJavaScriptPrompt(prompt: prompt, defaultText: defaultText, completion: completionHandler)
    }

    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
        toast("首版未启用网页相机、麦克风或其他设备权限。")
    }

    func webView(_ webView: WKWebView,
                 requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
}

// MARK: - Document picker / presentation

extension WebShellViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard controller === exportPicker else { return }
        finishExport(saved: true)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        guard controller === exportPicker else { return }
        finishExport(saved: false)
    }
}

extension WebShellViewController: UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard let picker = exportPicker else {
            schedulePresentationDrain()
            return
        }
        // Only the export picker registers this delegate. If UIKit has already
        // cleared a mismatched presentation controller reference, do not let
        // that hide a real cancellation.
        if let current = picker.presentationController, current !== presentationController {
            schedulePresentationDrain()
            return
        }

        // A swipe-down dismissal does not call documentPickerWasCancelled.
        // A successful export, on the other hand, reports through
        // didPickDocumentsAt just after the transition finishes. Give that
        // success callback a moment to arrive before deciding it was a cancel.
        schedulePresentationDrain()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak picker] in
            guard let self, let picker, self.exportPicker === picker else { return }
            self.finishExport(saved: false)
        }
    }
}

// MARK: - DownloadManagerDelegate

extension WebShellViewController: DownloadManagerDelegate {
    func downloadManager(_ manager: DownloadManager, didFinish outcome: DownloadOutcome) {
        if isClearing {
            if case .success(let fileURL, _, _) = outcome {
                try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent())
            }
            downloadOverlay.hide()
            downloadAttemptID = nil
            downloadFlowActive = false
            return
        }
        handleDownloadOutcome(outcome)
    }
}
