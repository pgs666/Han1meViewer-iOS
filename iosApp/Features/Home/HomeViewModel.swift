import Combine
import Foundation
import Han1meShared
import Nuke

@MainActor
final class HomeViewModel: ObservableObject {
    enum State {
        case idle
        case loading
        case loaded(HomeScreenSnapshot)
        case failed(message: String, isIPBlocked: Bool)
    }

    @Published private(set) var state: State = .idle

    private let homeFeature: HomeFeature
    private let imagePrefetcher = ImagePrefetcher(destination: .memoryCache)
    private var loadTask: Task<Void, Never>?
    private var trailerTask: Task<Void, Never>?
    private var loadGeneration = 0

    init(homeFeature: HomeFeature) {
        self.homeFeature = homeFeature
    }

    deinit {
        loadTask?.cancel()
        trailerTask?.cancel()
        imagePrefetcher.stopPrefetching()
    }

    func loadIfNeeded() {
        switch state {
        case .idle, .failed:
            load()
        case .loading, .loaded:
            return
        }
    }

    func load() {
        let generation = beginLoad()
        state = .loading
        loadTask = Task { [weak self] in
            await self?.loadHome(generation: generation)
        }
    }

    func refresh() async {
        let generation = beginLoad()
        await loadHome(generation: generation)
    }

    private func beginLoad() -> Int {
        loadTask?.cancel()
        trailerTask?.cancel()
        loadGeneration += 1
        return loadGeneration
    }

    private func loadHome(generation: Int) async {
        do {
            let snapshot = try await CloudflareRetryCenter.retryOnCloudflare {
                try await self.homeFeature.loadHome()
            }
            guard !Task.isCancelled, generation == loadGeneration else { return }
            let home = HomeScreenSnapshot(snapshot)
            state = .loaded(home)
            prefetchInitialCovers(for: home)
            if !AppDomain.isAVSite, !home.sections.contains(where: { $0.key == Self.trailerKey }) {
                startTrailerLoad(generation: generation)
            }
        } catch is CancellationError {
            if generation == loadGeneration, case .loading = state {
                state = .idle
            }
            return
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            state = .failed(
                message: ErrorMessage.userFriendly(error),
                isIPBlocked: DomainErrorCode.isIPBlocked(error)
            )
        }
    }

    private static let trailerKey = "newAnimeTrailer"

    private static var trailersHidden: Bool {
        let hidden = UserDefaults.standard.string(forKey: HomeSectionStorage.current.hiddenKey) ?? "aiGenerated"
        return hidden.split(separator: ",").contains(Substring(trailerKey))
    }

    private func prefetchInitialCovers(for home: HomeScreenSnapshot) {
        var requests: [ImageRequest] = []
        if let bannerUrl = home.banner?.imageUrl.flatMap(URL.init(string:)) {
            requests.append(ImageRequest(url: bannerUrl, processors: [.resize(width: 440)]))
        }
        let defaultCoverWidth = VideoCardLayoutMetrics.defaultHomeCoverWidth
        for section in home.sections.prefix(3) {
            for video in section.videos.prefix(6) {
                if let url = video.coverUrl.flatMap(URL.init(string:)) {
                    requests.append(ImageRequest(url: url, processors: [.resize(width: defaultCoverWidth)]))
                }
            }
        }
        guard !requests.isEmpty else { return }
        imagePrefetcher.startPrefetching(with: requests)
    }

    private func startTrailerLoad(generation: Int) {
        let homeFeature = self.homeFeature
        trailerTask = Task { [weak self, homeFeature] in
            // A hidden rail costs no search request. If the user unhides it in
            // Settings, finish this phase without requiring a homepage refresh.
            let changes = NotificationCenter.default.notifications(named: UserDefaults.didChangeNotification)
            if Self.trailersHidden {
                for await _ in changes {
                    if Task.isCancelled { return }
                    if !Self.trailersHidden { break }
                }
            }
            guard !Task.isCancelled, let trailer = try? await homeFeature.loadTrailers() else { return }
            guard !Task.isCancelled, let self, generation == self.loadGeneration,
                  case .loaded(var home) = self.state, let row = HomeSectionRow(trailer) else { return }
            home.sections.append(row)
            self.state = .loaded(home)
        }
    }
}

struct HomeScreenSnapshot: Equatable {
    let banner: HomeBannerRow?
    var sections: [HomeSectionRow]

    init(_ snapshot: HomeFeedSnapshot) {
        if let title = snapshot.bannerTitle {
            banner = HomeBannerRow(
                title: title,
                description: snapshot.bannerDescription,
                imageUrl: snapshot.bannerImageUrl,
                videoCode: snapshot.bannerVideoCode
            )
        } else {
            banner = nil
        }

        let sectionCount = Int(snapshot.homeSectionCount())
        sections = (0..<sectionCount).compactMap { sectionIndex -> HomeSectionRow? in
            guard let section = snapshot.homeSectionAt(index: Int32(sectionIndex)) else {
                return nil
            }

            return HomeSectionRow(section)
        }
    }
}

struct HomeBannerRow: Equatable {
    let title: String
    let description: String?
    let imageUrl: String?
    let videoCode: String?

    var canOpenVideo: Bool {
        videoCode?.isEmpty == false
    }
}

struct HomeSectionRow: Identifiable, Equatable {
    let key: String
    let title: String
    let videos: [HomeVideoRow]

    var id: String { key }

    init?(_ snapshot: HomeSectionSnapshot) {
        key = snapshot.key
        title = Self.localizedTitle(for: snapshot.key)
        videos = (0..<Int(snapshot.videoCount())).compactMap { index in
            guard let video = snapshot.videoAt(index: Int32(index)) else { return nil }
            return HomeVideoRow(
                videoCode: video.videoCode,
                title: video.title,
                coverUrl: video.coverUrl,
                duration: video.duration,
                views: video.views,
                uploadTime: video.uploadTime,
                artist: video.artist,
                reviews: video.reviews
            )
        }
        guard !videos.isEmpty else { return nil }
    }

    static func localizedTitle(for key: String, isAVSite: Bool = AppDomain.isAVSite) -> String {
        if isAVSite {
            switch key {
            case "ecchiAnime":
                return String(localized: "home.section.av.latest_av")
            case "shortEpisodeAnime":
                return String(localized: "home.section.av.amateur")
            case "motionAnime":
                return String(localized: "home.section.av.uncensored")
            case "threeDCG":
                return String(localized: "home.section.av.ai_decensored")
            case "twoPointFiveDAnime":
                return String(localized: "home.section.av.chinese_av")
            case "twoDAnime":
                return String(localized: "home.section.av.chinese_amateur")
            case "aiGenerated":
                return String(localized: "home.section.av.chinese_subtitle")
            case "mmd":
                return String(localized: "home.section.av.today_ranking")
            case "cosplay":
                return String(localized: "home.section.av.monthly_ranking")
            default:
                break
            }
        }
        switch key {
        case "latestRelease":
            return String(localized: "home.section.latest_release")
        case "latestHanime":
            return String(localized: "home.section.latest_hanime")
        case "ecchiAnime":
            return String(localized: "home.section.ecchi_anime")
        case "shortEpisodeAnime":
            return String(localized: "home.section.short_episode_anime")
        case "motionAnime":
            return String(localized: "home.section.motion_anime")
        case "threeDCG":
            return String(localized: "home.section.three_d_cg")
        case "twoPointFiveDAnime":
            return String(localized: "home.section.two_point_five_d")
        case "twoDAnime":
            return String(localized: "home.section.two_d")
        case "aiGenerated":
            return String(localized: "home.section.ai_generated")
        case "mmd":
            return String(localized: "home.section.mmd")
        case "cosplay":
            return String(localized: "home.section.cosplay")
        case "watchingNow":
            return String(localized: "home.section.watching_now")
        case "newAnimeTrailer":
            return String(localized: "home.section.new_anime_trailer")
        default:
            return key
        }
    }
}

struct HomeVideoRow: Identifiable, Equatable {
    let videoCode: String
    let title: String
    let coverUrl: String?
    let duration: String?
    let views: String?
    let uploadTime: String?
    let artist: String?
    let reviews: String?

    var id: String { videoCode }

    var footerMetadata: String {
        [reviews, uploadTime]
            .compactMap { value in
                guard let value, !value.isEmpty else { return nil }
                return value
            }
            .joined(separator: " · ")
    }
}
