import SwiftUI
import WebKit
import Han1meShared

struct LoginView: View {
    let webLoginFeature: WebLoginFeature
    let onLoginSuccess: () -> Void
    private let loginBaseURL = AppDomain.currentBaseURL
    private let loginHost = AppDomain.currentHost

    @Environment(\.dismiss) private var dismiss
    @State private var status: LoginStatus = .idle
    @State private var reloadToken = UUID()

    var body: some View {
        VStack(spacing: 0) {
            WebLoginStatusBar(status: status, host: loginHost)

            WebLoginView(
                reloadToken: reloadToken,
                loginBaseURL: loginBaseURL,
                loginHost: loginHost,
                webLoginFeature: webLoginFeature,
                status: $status,
                onLoginSuccess: {
                    let callback = onLoginSuccess
                    dismiss()
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        callback()
                    }
                }
            )
        }
        .navigationTitle("账号登录")
        .navigationBarTitleDisplayMode(.inline)
        .hidesTabBarOnAppear()
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Image(systemName: "arrow.clockwise")
                    .renderingMode(.template)
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        status = .loading
                        reloadToken = UUID()
                    }
                    .accessibilityLabel("刷新登录页")
                    .accessibilityAddTraits(.isButton)
            }
        }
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
}

private enum LoginStatus: Equatable {
    case idle
    case loading
    case imported
    case failed(String)
}

private struct WebLoginStatusBar: View {
    let status: LoginStatus
    let host: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                switch status {
                case .idle:
                    Label("请在网页中完成登录", systemImage: "globe")
                case .loading:
                    ProgressView()
                    Text("正在载入登录页")
                case .imported:
                    Label("已同步登录 Cookie", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            (Text("当前站点：") + Text(verbatim: host))
                .foregroundStyle(.secondary)
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground))
    }

}

private struct WebLoginView: UIViewRepresentable {
    let reloadToken: UUID
    let loginBaseURL: String
    let loginHost: String
    let webLoginFeature: WebLoginFeature
    @Binding var status: LoginStatus
    let onLoginSuccess: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            loginBaseURL: loginBaseURL,
            loginHost: loginHost,
            webLoginFeature: webLoginFeature,
            status: $status,
            onLoginSuccess: onLoginSuccess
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
        context.coordinator.webView = webView
        webView.configuration.websiteDataStore.httpCookieStore.add(context.coordinator)
        context.coordinator.reloadToken = reloadToken
        context.coordinator.loadLoginPage(in: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.reloadToken != reloadToken {
            context.coordinator.reloadToken = reloadToken
            context.coordinator.loadLoginPage(in: webView)
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
        coordinator.webView = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        var reloadToken: UUID?
        weak var webView: WKWebView?
        private let importStateQueue = DispatchQueue(label: "app.han1me.login.cookie-import")

        private let loginBaseURL: String
        private let loginHost: String
        private let webLoginFeature: WebLoginFeature
        private let onLoginSuccess: () -> Void
        private var didCompleteLogin = false
        private var isImportingLogin = false
        @Binding private var status: LoginStatus

        init(
            loginBaseURL: String,
            loginHost: String,
            webLoginFeature: WebLoginFeature,
            status: Binding<LoginStatus>,
            onLoginSuccess: @escaping () -> Void
        ) {
            self.loginBaseURL = loginBaseURL
            self.loginHost = loginHost
            self.webLoginFeature = webLoginFeature
            self.onLoginSuccess = onLoginSuccess
            _status = status
        }

        func loadLoginPage(in webView: WKWebView) {
            didCompleteLogin = false
            isImportingLogin = false
            guard let loginURL = AppDomain.appending("login", to: loginBaseURL) else {
                status = .failed(String(localized: "登录地址无效"))
                return
            }
            status = .loading
            webView.load(URLRequest(url: loginURL))
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            status = .idle
            correctJavchuLoginBranding(in: webView)
            if isPotentialLoginCompletionURL(webView.url) {
                scheduleCookieImport(from: webView, reportErrors: false)
            }
            evaluateLoginSuccess(in: webView)
        }

        /// Javchu currently reuses Hanime's login template and leaves
        /// "Hanime1.me" in its introductory copy. Keep the WebView tied to
        /// javchu.com and correct only that misleading text node.
        private func correctJavchuLoginBranding(in webView: WKWebView) {
            guard loginHost == "javchu.com" || loginHost.hasSuffix(".javchu.com") else {
                return
            }
            let script = """
            (() => {
              const root = document.querySelector('#loginModal');
              if (!root) return;
              const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
              let node;
              while ((node = walker.nextNode())) {
                node.nodeValue = node.nodeValue.replace(/Hanime1\\.me/gi, 'Javchu');
              }
            })();
            """
            webView.evaluateJavaScript(script)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            status = .failed(ErrorMessage.userFriendly(error))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            status = .failed(ErrorMessage.userFriendly(error))
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if isPotentialLoginCompletionURL(navigationAction.request.url) {
                scheduleCookieImport(from: webView, reportErrors: false)
            }
            decisionHandler(.allow)
        }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            guard let webView else { return }
            scheduleCookieImport(from: webView, reportErrors: false)
        }

        private func evaluateLoginSuccess(in webView: WKWebView) {
            guard tryBeginImport() else {
                return
            }
            // Reset so the actual import can proceed if JS detects login
            importStateQueue.sync { isImportingLogin = false }

            let script = """
            (() => {
              const hrefs = Array.from(document.querySelectorAll('a[href], form[action]'))
                .map((element) => (element.getAttribute('href') || element.getAttribute('action') || '').toLowerCase());
              const text = (document.body && document.body.innerText || '').toLowerCase();
              const hasLogoutAction = hrefs.some((href) => href.includes('logout') || href.includes('signout'));
              const hasLogoutText = text.includes('登出') || text.includes('注销') || text.includes('logout') || text.includes('sign out');
              const userTrigger = document.querySelector('#user-modal-trigger');
              const hasUserMenu = userTrigger && /\\/user\\/\\d+/.test(userTrigger.getAttribute('href') || '');
              return hasLogoutAction || hasLogoutText || hasUserMenu;
            })();
            """

            webView.evaluateJavaScript(script) { [weak self, weak webView] result, _ in
                guard let self, let webView else { return }
                guard result as? Bool == true else {
                    return
                }
                Task { @MainActor in
                    self.scheduleCookieImport(from: webView, reportErrors: true)
                }
            }
        }

        private func isPotentialLoginCompletionURL(_ url: URL?) -> Bool {
            guard let url,
                  let host = url.host,
                  AppDomain.cookieDomain(loginHost, matches: host) ||
                    AppDomain.cookieDomain(host, matches: loginHost) else {
                return false
            }
            let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            return path != "login"
        }

        private func scheduleCookieImport(from webView: WKWebView, reportErrors: Bool) {
            Task { @MainActor [weak self, weak webView] in
                guard let self, let webView else { return }
                try? await Task.sleep(nanoseconds: 500_000_000)
                self.importConfirmedLoginCookies(from: webView, reportErrors: reportErrors)
            }
        }

        private func importConfirmedLoginCookies(from webView: WKWebView, reportErrors: Bool) {
            guard tryBeginImport() else {
                return
            }

            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self = self else { return }
                let siteCookies = cookies.filter { cookie in
                    AppDomain.cookieDomain(cookie.domain, matches: self.loginHost)
                }

                let cookieJson = LoginView.encodeCookiesForImport(siteCookies)

                guard let cookieJson, !cookieJson.isEmpty else {
                    Task { @MainActor in
                        self.finishImport()
                    }
                    return
                }

                Task { @MainActor in
                    guard !self.isResolved() else {
                        self.finishImport()
                        return
                    }
                    do {
                        let snapshot = try await self.webLoginFeature.importConfirmedLoginCookiesJson(
                            cookieJson: cookieJson,
                            fallbackDomain: self.loginHost
                        )
                        if snapshot.isLoggedIn {
                            self.status = .imported
                            self.markResolved()
                            self.onLoginSuccess()
                        } else {
                            self.finishImport()
                        }
                    } catch {
                        self.finishImport()
                        if reportErrors {
                            self.status = .failed(ErrorMessage.userFriendly(error))
                        }
                    }
                }
            }
        }

        private func tryBeginImport() -> Bool {
            importStateQueue.sync {
                guard !didCompleteLogin, !isImportingLogin else {
                    return false
                }
                isImportingLogin = true
                return true
            }
        }

        private func finishImport() {
            importStateQueue.sync {
                isImportingLogin = false
            }
        }

        private func markResolved() {
            importStateQueue.sync {
                didCompleteLogin = true
                isImportingLogin = false
            }
        }

        private func isResolved() -> Bool {
            importStateQueue.sync {
                didCompleteLogin
            }
        }
    }

}
