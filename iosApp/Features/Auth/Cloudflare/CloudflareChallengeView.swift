import SwiftUI
import UIKit
import WebKit
import Han1meShared

/// Presents `CloudflareChallengeView` modally on the topmost active
/// `UIViewController` instead of a root-level SwiftUI `.fullScreenCover`.
/// This ensures challenges triggered inside `.sheet` contexts (e.g.
/// `CommentRepliesView` or deep-linked `VideoDetailView`) still present
/// reliably and never wedge `CloudflareRetryCenter`.
@MainActor
private final class CloudflareTopMostPresenter: ObservableObject {
    private weak var presentedHost: UIViewController?
    private var isPresenting = false
    private var retryWorkItem: DispatchWorkItem?

    func present(url: URL, cloudflareFeature: CloudflareFeature) {
        guard !isPresenting, presentedHost == nil else { return }
        isPresenting = true
        attemptPresentation(url: url, cloudflareFeature: cloudflareFeature, remainingRetries: 6)
    }

    private func attemptPresentation(
        url: URL,
        cloudflareFeature: CloudflareFeature,
        remainingRetries: Int
    ) {
        guard let topVC = Self.topMostViewController() else {
            finish(outcome: .failed(String(localized: "Cloudflare 验证已取消")))
            return
        }
        if topVC.isBeingPresented || topVC.isBeingDismissed {
            if remainingRetries > 0 {
                let item = DispatchWorkItem { [weak self] in
                    self?.attemptPresentation(
                        url: url,
                        cloudflareFeature: cloudflareFeature,
                        remainingRetries: remainingRetries - 1
                    )
                }
                retryWorkItem?.cancel()
                retryWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
            } else {
                finish(outcome: .failed(String(localized: "Cloudflare 验证已取消")))
            }
            return
        }

        var didFinish = false
        let complete: (ChallengeOutcome) -> Void = { [weak self] outcome in
            guard !didFinish else { return }
            didFinish = true
            self?.dismissAndFinish(outcome: outcome)
        }

        let view = CloudflareChallengeView(
            url: url,
            cloudflareFeature: cloudflareFeature,
            onResolved: { complete(.resolved) },
            onCancelled: { reason in complete(.failed(reason)) }
        )
        let host = UIHostingController(rootView: view)
        host.modalPresentationStyle = .fullScreen
        presentedHost = host
        topVC.present(host, animated: true)
    }

    private func dismissAndFinish(outcome: ChallengeOutcome) {
        retryWorkItem?.cancel()
        retryWorkItem = nil
        guard let host = presentedHost else {
            finish(outcome: outcome)
            return
        }
        presentedHost = nil
        if host.presentingViewController != nil && !host.isBeingDismissed {
            host.dismiss(animated: true) { [weak self] in
                self?.finish(outcome: outcome)
            }
        } else {
            finish(outcome: outcome)
        }
    }

    private func finish(outcome: ChallengeOutcome) {
        retryWorkItem?.cancel()
        retryWorkItem = nil
        presentedHost = nil
        isPresenting = false
        switch outcome {
        case .resolved:
            CloudflareRetryCenter.signalResolved()
        case .failed(let reason):
            CloudflareRetryCenter.signalFailed(reason: reason)
        }
    }

    private static func topMostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let keyWindow = activeScene?.windows.first(where: { $0.isKeyWindow }) ?? activeScene?.windows.first
        guard var top = keyWindow?.rootViewController else { return nil }
        while let next = top.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        return top
    }
}

struct CloudflareChallengePresenter: ViewModifier {
    let cloudflareFeature: CloudflareFeature

    @StateObject private var presenter = CloudflareTopMostPresenter()

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: CloudflareChallengeCenter.requestNotification)) { notification in
                let url = (notification.userInfo?[CloudflareChallengeCenter.urlKey] as? URL)
                    ?? URL(string: AppDomain.currentHomeURL)
                guard let url else { return }
                presenter.present(url: url, cloudflareFeature: cloudflareFeature)
            }
    }
}

private enum ChallengeOutcome {
    case resolved
    case failed(String)
}

private struct CloudflareChallengeView: View {
    let url: URL
    let cloudflareFeature: CloudflareFeature
    let onResolved: () -> Void
    let onCancelled: (String) -> Void

    @State private var status: ChallengeStatus = .loading
    @State private var didFinish = false

    var body: some View {
        CompatibleNavigationStack {
            VStack(spacing: 0) {
                CloudflareStatusBar(status: status)

                CloudflareWebView(
                    url: url,
                    cloudflareFeature: cloudflareFeature,
                    status: $status,
                    onResolved: {
                        guard !didFinish else { return }
                        didFinish = true
                        onResolved()
                    }
                )
            }
            .navigationTitle("Cloudflare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("取消") {
                        cancelChallenge()
                    }
                }
            }
        }
        .onDisappear { cancelChallenge() }
    }

    @MainActor
    private func cancelChallenge() {
        guard !didFinish else { return }
        didFinish = true
        let reason: String
        if case .failed(let message) = status {
            reason = message
        } else {
            reason = String(localized: "Cloudflare 验证已取消")
        }
        onCancelled(reason)
    }
}

private enum ChallengeStatus: Equatable {
    case loading
    case waiting
    case importing
    case resolved
    case failed(String)
}

private struct CloudflareStatusBar: View {
    let status: ChallengeStatus

    var body: some View {
        HStack(spacing: 8) {
            switch status {
            case .loading:
                ProgressView()
                Text("正在打开验证页面")
            case .waiting:
                Label("请在网页中完成验证", systemImage: "shield")
            case .importing:
                ProgressView()
                Text("正在同步 Cloudflare Cookie")
            case .resolved:
                Label("Cloudflare 验证已同步", systemImage: "checkmark.shield.fill")
                    .foregroundStyle(.green)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground))
    }
}

private struct CloudflareWebView: UIViewRepresentable {
    let url: URL
    let cloudflareFeature: CloudflareFeature
    @Binding var status: ChallengeStatus
    let onResolved: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            cloudflareFeature: cloudflareFeature,
            challengeURL: url,
            status: $status,
            onResolved: onResolved
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        if #available(iOS 26.0, *) {
            webView.scrollView.topEdgeEffect.style = .soft
        }
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        configuration.websiteDataStore.httpCookieStore.add(context.coordinator)

        context.coordinator.prepareAndLoad(url: url, in: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
        webView.navigationDelegate = nil
        coordinator.detachWebView()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        private let cloudflareFeature: CloudflareFeature
        private let challengeHost: String
        private let status: Binding<ChallengeStatus>
        private let onResolved: () -> Void
        private weak var webView: WKWebView?

        private var isImporting = false
        private var didResolve = false
        private let importStateQueue = DispatchQueue(label: "com.han1me.cf-import-state")
        private var pendingCookiesChangedWorkItem: DispatchWorkItem?
        private var baselineClearanceValue: String?
        private var hasFinishedMainFrame = false
        private var mainFramePassedChallenge = false
        private var navigationGeneration = 0

        init(cloudflareFeature: CloudflareFeature, challengeURL: URL, status: Binding<ChallengeStatus>, onResolved: @escaping () -> Void) {
            self.cloudflareFeature = cloudflareFeature
            self.challengeHost = challengeURL.host?.lowercased() ?? ""
            self.status = status
            self.onResolved = onResolved
        }

        func prepareAndLoad(url: URL, in webView: WKWebView) {
            self.webView = webView
            status.wrappedValue = .loading
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self, weak webView] cookies in
                guard let self, let webView, !self.isResolved else { return }
                self.baselineClearanceValue = self.clearanceCookie(in: cookies)?.value
                webView.load(URLRequest(url: url))
            }
        }

        func detachWebView() {
            pendingCookiesChangedWorkItem?.cancel()
            pendingCookiesChangedWorkItem = nil
            webView = nil
        }

        // MARK: - WKHTTPCookieStoreObserver

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            guard !isResolved else { return }

            pendingCookiesChangedWorkItem?.cancel()

            let workItem = DispatchWorkItem { [weak self, weak webView] in
                guard let self, let webView, !self.isResolved else { return }
                self.evaluateChallengeCompletion(in: webView)
            }
            pendingCookiesChangedWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: workItem)
        }

        // MARK: - WKNavigationDelegate

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            navigationGeneration += 1
            pendingCookiesChangedWorkItem?.cancel()
            pendingCookiesChangedWorkItem = nil
            hasFinishedMainFrame = false
            mainFramePassedChallenge = false
            if status.wrappedValue != .importing {
                status.wrappedValue = .loading
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            if navigationResponse.isForMainFrame {
                if let response = navigationResponse.response as? HTTPURLResponse {
                    let isSuccessStatus = (200..<300).contains(response.statusCode)
                    let hasMitigatedHeader = response.allHeaderFields.contains { key, value in
                        guard String(describing: key).lowercased() == "cf-mitigated" else { return false }
                        let normalized = String(describing: value).lowercased()
                        return normalized == "challenge" || normalized == "true"
                    }
                    let hostMatches = matchesChallengeHost(response.url?.host)
                    mainFramePassedChallenge = isSuccessStatus && !hasMitigatedHeader && hostMatches
                } else {
                    mainFramePassedChallenge = false
                }
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !isResolved else { return }
            hasFinishedMainFrame = true
            if status.wrappedValue != .importing {
                status.wrappedValue = .waiting
            }
            evaluateChallengeCompletion(in: webView)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard !Self.isBenignNavigationInterruption(error) else { return }
            status.wrappedValue = .failed(ErrorMessage.userFriendly(error))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard !Self.isBenignNavigationInterruption(error) else { return }
            status.wrappedValue = .failed(ErrorMessage.userFriendly(error))
        }

        private func evaluateChallengeCompletion(in webView: WKWebView) {
            guard hasFinishedMainFrame, !isResolved, matchesChallengeHost(webView.url?.host) else { return }
            let expectedGeneration = navigationGeneration

            let checkScript = """
            (() => {
                if (document.readyState !== 'complete') return false;
                if (typeof window._cf_chl_opt !== 'undefined') return false;
                const selectors = [
                    '#challenge-form',
                    '#challenge-stage',
                    '#challenge-running',
                    '#challenge-success-text',
                    '#challenge-error-text',
                    'iframe[src*="challenges.cloudflare.com"]'
                ];
                return !selectors.some(selector => document.querySelector(selector));
            })();
            """
            webView.evaluateJavaScript(checkScript) { [weak self, weak webView] result, _ in
                guard let self, let webView, !self.isResolved,
                      self.hasFinishedMainFrame,
                      self.navigationGeneration == expectedGeneration,
                      self.matchesChallengeHost(webView.url?.host) else { return }
                guard (result as? Bool) == true else {
                    if self.status.wrappedValue != .importing {
                        self.status.wrappedValue = .waiting
                    }
                    return
                }
                self.importClearanceCookies(from: webView, expectedGeneration: expectedGeneration)
            }
        }

        private func importClearanceCookies(from webView: WKWebView, expectedGeneration: Int) {
            guard tryBeginImport() else {
                return
            }

            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self else { return }
                guard !self.isResolved,
                      self.hasFinishedMainFrame,
                      self.navigationGeneration == expectedGeneration else {
                    self.finishImport()
                    return
                }

                guard let clearanceCookie = self.clearanceCookie(in: cookies) else {
                    self.finishImport()
                    return
                }

                // A persisted clearance cookie may be the same stale value that
                // caused the original request to be challenged. Accept it only
                // after a 2xx non-challenge main-frame response on the target
                // host, or when Cloudflare issued a new clearance cookie.
                let clearanceWasUpdated = self.baselineClearanceValue != clearanceCookie.value
                guard clearanceWasUpdated || self.mainFramePassedChallenge else {
                    self.finishImport()
                    Task { @MainActor in
                        self.status.wrappedValue = .waiting
                    }
                    return
                }

                // Only import cf_clearance so WebView cookies never overwrite
                // the app's existing login/CSRF session cookies.
                let cookieJson = Self.encodeCookiesForImport([clearanceCookie])

                guard let cookieJson, !cookieJson.isEmpty else {
                    self.finishImport()
                    return
                }

                Task { @MainActor in
                    self.status.wrappedValue = .importing
                    do {
                        let snapshot = try await self.cloudflareFeature.importChallengeCookiesJson(
                            cookieJson: cookieJson,
                            fallbackDomain: self.challengeHost
                        )
                        self.finishImport()
                        if snapshot.hasClearance {
                            self.markResolved()
                            self.status.wrappedValue = .resolved
                            self.onResolved()
                        } else {
                            self.status.wrappedValue = .waiting
                        }
                    } catch {
                        self.finishImport()
                        self.status.wrappedValue = .failed(ErrorMessage.userFriendly(error))
                    }
                }
            }
        }

        private func matchesChallengeHost(_ host: String?) -> Bool {
            guard let host, !challengeHost.isEmpty else { return false }
            return AppDomain.cookieDomain(challengeHost, matches: host)
        }

        private static func isBenignNavigationInterruption(_ error: Error) -> Bool {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                return true
            }
            // WebKitErrorFrameLoadInterruptedByPolicyChange (102) happens on redirects.
            if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
                return true
            }
            return false
        }

        private func clearanceCookie(in cookies: [HTTPCookie]) -> HTTPCookie? {
            let now = Date()
            return cookies
                .filter { cookie in
                    guard cookie.name == "cf_clearance", !cookie.value.isEmpty else { return false }
                    let matchesHost = !challengeHost.isEmpty &&
                        AppDomain.cookieDomain(cookie.domain, matches: challengeHost)
                    let hasNotExpired = cookie.expiresDate.map { $0 > now } ?? true
                    return matchesHost && hasNotExpired
                }
                .sorted { lhs, rhs in
                    (lhs.expiresDate ?? .distantFuture) > (rhs.expiresDate ?? .distantFuture)
                }
                .first
        }

        fileprivate static func encodeCookiesForImport(_ cookies: [HTTPCookie]) -> String? {
            let payload: [[String: Any]] = cookies.compactMap { cookie in
                guard !cookie.name.isEmpty, !cookie.value.isEmpty else {
                    return nil
                }
                var entry: [String: Any] = [
                    "name": cookie.name,
                    "value": cookie.value,
                ]
                if !cookie.domain.isEmpty {
                    entry["domain"] = cookie.domain
                }
                if !cookie.path.isEmpty {
                    entry["path"] = cookie.path
                }
                if let expiresDate = cookie.expiresDate {
                    entry["expiresAtEpochMillis"] = Int64(expiresDate.timeIntervalSince1970 * 1000)
                }
                entry["secure"] = cookie.isSecure
                entry["httpOnly"] = cookie.isHTTPOnly
                return entry
            }

            guard !payload.isEmpty, let data = try? JSONSerialization.data(withJSONObject: payload) else {
                return nil
            }
            return String(data: data, encoding: .utf8)
        }

        private var isResolved: Bool {
            importStateQueue.sync {
                didResolve
            }
        }

        private func tryBeginImport() -> Bool {
            importStateQueue.sync {
                guard !didResolve, !isImporting else {
                    return false
                }
                isImporting = true
                return true
            }
        }

        private func finishImport() {
            importStateQueue.sync {
                isImporting = false
            }
        }

        private func markResolved() {
            importStateQueue.sync {
                didResolve = true
                isImporting = false
            }
        }
    }
}
