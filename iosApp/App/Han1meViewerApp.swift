import SwiftUI
import UIKit
import Han1meShared
import Nuke

@main
struct Han1meViewerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let sharedEnvironment = SharedAppEnvironment(
        driverFactory: DatabaseDriverFactory(),
        preferencesStorage: IosPreferencesStorage(),
        baseUrl: AppDomain.currentBaseURL,
        homeUrl: AppDomain.currentHomeURL
    )
    @StateObject private var homeTabBarVisibility = TabBarVisibilityController()
    @StateObject private var followingTabBarVisibility = TabBarVisibilityController()
    @StateObject private var mineTabBarVisibility = TabBarVisibilityController()
    @StateObject private var searchTabBarVisibility = TabBarVisibilityController()
    @State private var selectedTab: MainTab = .home
    @State private var searchLaunchRequest: SearchLaunchRequest?
    @State private var deepLinkedVideo: DeepLinkedVideo?
    /// Per-tab "pop to root" signal. Tapping ANY tab — including the
    /// currently selected one — bumps that tab's signal, which a hidden
    /// helper (PopToRootOnSignal) inside that tab observes and uses to
    /// pop the enclosing UINavigationController back to its root view
    /// controller. Pushed sub-pages (e.g. VideoDetailView) are deinit'd
    /// and their resources released; the tab's root view itself is NOT
    /// rebuilt.
    @State private var homeTabPopSignal = UUID()
    @State private var followingTabPopSignal = UUID()
    @State private var mineTabPopSignal = UUID()
    @State private var searchTabPopSignal = UUID()

    /// Binding wrapper around `selectedTab`. SwiftUI calls `.set` even
    /// when the user taps the already-selected tab, so we use this to
    /// detect every tab-tap and bump that tab's pop signal regardless
    /// of whether selection actually changed.
    private var tabSelection: Binding<MainTab> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                bumpPopSignal(for: newValue)
                selectedTab = newValue
            }
        )
    }

    private func bumpPopSignal(for tab: MainTab) {
        switch tab {
        case .home:      homeTabPopSignal = UUID()
        case .following: followingTabPopSignal = UUID()
        case .mine:      mineTabPopSignal = UUID()
        case .search:
            if #unavailable(iOS 26.0) {
                searchTabPopSignal = UUID()
            }
        }
    }

    init() {
        CrashReporter.install()
        Self.configureImagePipeline()
    }

    private static func configureImagePipeline() {
        var config = ImagePipeline.Configuration.withDataCache(
            name: "com.github.kean.Nuke.Cache",
            sizeLimit: 200 * 1024 * 1024
        )
        let imageCache = ImageCache.shared
        imageCache.costLimit = 100 * 1024 * 1024
        imageCache.countLimit = 250
        config.imageCache = imageCache
        config.isDecompressionEnabled = true
        config.isTaskCoalescingEnabled = true
        ImagePipeline.shared = ImagePipeline(configuration: config)
    }

    var body: some Scene {
        WindowGroup {
            rootView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Paint the entire scene, but let controls respect its safe areas.
                .background(Color(uiColor: .systemBackground).ignoresSafeArea())
                .environment(\.searchFeature, sharedEnvironment.searchFeature())
                .onAppear {
                    DownloadManager.shared.configure(environment: sharedEnvironment)
                    AppLogger.log("app launched ios=\(UIDevice.current.systemVersion)")
                }
                .onReceive(NotificationCenter.default.publisher(for: SearchNavigationCenter.requestNotification)) { notification in
                    if let keyword = notification.userInfo?[SearchNavigationCenter.keywordKey] as? String {
                        openSearch(keyword: keyword)
                    }
                }
                .onOpenURL { url in
                    handleDeepLink(url)
                }
                .modifier(ClipboardVideoLinkPresenter(presentedVideo: $deepLinkedVideo))
                .sheet(item: $deepLinkedVideo) { item in
                    CompatibleNavigationStack {
                        VideoDetailView(
                            videoCode: item.videoCode,
                            videoFeature: sharedEnvironment.videoFeature(),
                            commentFeature: sharedEnvironment.commentFeature()
                        )
                    }
                    .environment(\.tabBarVisibility, nil)
                    .presentationDragIndicator(.visible)
                }
                .modifier(
                    CloudflareChallengePresenter(
                        cloudflareFeature: sharedEnvironment.cloudflareFeature()
                    )
                )
        }
    }

    @ViewBuilder
    private var rootView: some View {
        if #available(iOS 26.0, *) {
            modernTabView
        } else {
            legacyTabView
        }
    }

    @available(iOS 26.0, *)
    private var modernTabView: some View {
        TabView(selection: tabSelection) {
            Tab("首页", systemImage: "house.fill", value: MainTab.home) {
                HomeView(environment: sharedEnvironment)
                    .environment(\.tabBarVisibility, homeTabBarVisibility)
                    .popsToRootWhen(signal: homeTabPopSignal)
            }

            Tab("关注", systemImage: "heart.fill", value: MainTab.following) {
                FollowingView(environment: sharedEnvironment)
                    .environment(\.tabBarVisibility, followingTabBarVisibility)
                    .popsToRootWhen(signal: followingTabPopSignal)
            }

            Tab("我的", systemImage: "person.crop.circle.fill", value: MainTab.mine) {
                MineView(environment: sharedEnvironment)
                    .environment(\.tabBarVisibility, mineTabBarVisibility)
                    .popsToRootWhen(signal: mineTabPopSignal)
            }

            Tab("搜索", systemImage: "magnifyingglass", value: MainTab.search, role: .search) {
                // NOTE: no .popsToRootWhen here. The PopToRootOnSignal helper
                // is a .background(UIViewControllerRepresentable) which, on the
                // iOS 26 search-role tab, disrupts the system's integrated
                // search-field layout (the search box renders wrong). The
                // search tab rarely needs the tap-to-pop behaviour anyway.
                SearchView(environment: sharedEnvironment, launchRequest: $searchLaunchRequest)
                    .environment(\.tabBarVisibility, searchTabBarVisibility)
            }
        }
        .tint(.red)
        // Keep the tab bar fully expanded while scrolling (do NOT collapse
        // it into the minimized pill on scroll-down) per user preference.
        .tabBarMinimizeBehavior(.never)
    }

    private var legacyTabView: some View {
        TabView(selection: tabSelection) {
            HomeView(environment: sharedEnvironment)
                .environment(\.tabBarVisibility, homeTabBarVisibility)
                .popsToRootWhen(signal: homeTabPopSignal)
                .tabItem {
                    Label("首页", systemImage: "house")
                }
                .tag(MainTab.home)

            FollowingView(environment: sharedEnvironment)
                .environment(\.tabBarVisibility, followingTabBarVisibility)
                .popsToRootWhen(signal: followingTabPopSignal)
                .tabItem {
                    Label("关注", systemImage: "heart")
                }
                .tag(MainTab.following)

            MineView(environment: sharedEnvironment)
                .environment(\.tabBarVisibility, mineTabBarVisibility)
                .popsToRootWhen(signal: mineTabPopSignal)
                .tabItem {
                    Label("我的", systemImage: "person.crop.circle")
                }
                .tag(MainTab.mine)

            SearchView(environment: sharedEnvironment, launchRequest: $searchLaunchRequest)
                .environment(\.tabBarVisibility, searchTabBarVisibility)
                .popsToRootWhen(signal: searchTabPopSignal)
                .tabItem {
                    Label("搜索", systemImage: "magnifyingglass")
                }
                .tag(MainTab.search)
        }
        .tint(.red)
    }

    private func handleDeepLink(_ url: URL) {
        if let videoCode = DeepLinkParser.videoCode(from: url) {
            deepLinkedVideo = DeepLinkedVideo(videoCode: videoCode)
            return
        }

        if let keyword = DeepLinkParser.searchKeyword(from: url) {
            openSearch(keyword: keyword)
        }
    }

    private func openSearch(keyword: String) {
        searchLaunchRequest = SearchLaunchRequest(sectionKey: "keyword", sectionTitle: keyword, keyword: keyword)
        selectedTab = .search
    }
}

private enum MainTab: Hashable {
    case home
    case following
    case mine
    case search
}

struct DeepLinkedVideo: Identifiable {
    let videoCode: String

    var id: String { videoCode }
}

enum DeepLinkParser {
    private static let videoPaths = ["watch", "videos", "video"]
    private static let appSchemes = ["han1me", "hanimeviewer"]

    static func clipboardVideoCode(from url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), url.user == nil, url.password == nil else { return nil }
        if !appSchemes.contains(scheme) {
            guard scheme == "https" || scheme == "http",
                  let path = AppDomain.videoLinkPath(for: url),
                  let first = path.first, videoPaths.contains(first.lowercased()),
                  path.count == 1 || path.count == 2 else { return nil }
            if path.count == 2 {
                return numericCode(path[1])
            }
        }
        return videoCode(from: url).flatMap(numericCode)
    }

    private static func numericCode(_ code: String) -> String? {
        guard code.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(code), value > 0 else { return nil }
        return code
    }

    static func videoCode(from url: URL) -> String? {
        if let queryVideoCode = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "v" || $0.name == "video" || $0.name == "videoCode" })?
            .value?
            .trimmedNonEmpty {
            return queryVideoCode
        }

        let pathParts = url.pathComponents.filter { $0 != "/" }
        if let markerIndex = pathParts.firstIndex(where: { videoPaths.contains($0.lowercased()) }),
           pathParts.indices.contains(markerIndex + 1) {
            return pathParts[markerIndex + 1].trimmedNonEmpty
        }

        if appSchemes.contains(url.scheme?.lowercased() ?? ""),
           let host = url.host?.trimmedNonEmpty {
            if host.allSatisfy({ $0.isNumber }) {
                return host
            }
            if videoPaths.contains(host.lowercased()) {
                return pathParts.first?.trimmedNonEmpty
            }
        }

        return nil
    }

    static func searchKeyword(from url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "q" || $0.name == "keyword" || $0.name == "search" })?
            .value?
            .trimmedNonEmpty
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
