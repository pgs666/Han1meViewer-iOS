import Foundation
import Han1meShared

@MainActor
final class OnlineWatchHistoryViewModel: PaginatedViewModel<OnlineWatchHistoryScreenSnapshot> {
    enum SortMode: String, CaseIterable, Identifiable {
        case latest
        case popular
        case oldest

        var id: String { rawValue }

        var title: String {
            switch self {
            case .latest:
                return String(localized: "online_history.sort.latest")
            case .popular:
                return String(localized: "online_history.sort.popular")
            case .oldest:
                return String(localized: "online_history.sort.oldest")
            }
        }
    }

    @Published var sortMode: SortMode = .latest
    @Published var actionErrorMessage: String?

    private let feature: OnlineWatchHistoryFeature
    private var mutationTask: Task<Void, Never>?
    private var deletedVideoCodes = Set<String>()

    init(feature: OnlineWatchHistoryFeature) {
        self.feature = feature
    }

    deinit {
        mutationTask?.cancel()
    }

    func changeSortMode(_ mode: SortMode) {
        guard sortMode != mode else { return }
        sortMode = mode
        load()
    }

    func delete(at offsets: IndexSet) {
        let snapshot: OnlineWatchHistoryScreenSnapshot
        switch state {
        case .loaded(let current):
            snapshot = current
            let videoCodes = offsets.map { snapshot.videos[$0].videoCode }
            deletedVideoCodes.formUnion(videoCodes)
            state = .loaded(snapshot.removing(videoCodes: videoCodes))
            enqueueDeletes(videoCodes: videoCodes, csrfToken: snapshot.csrfToken)
        case .loadingMore(let current):
            snapshot = current
            let videoCodes = offsets.map { snapshot.videos[$0].videoCode }
            deletedVideoCodes.formUnion(videoCodes)
            state = .loadingMore(snapshot.removing(videoCodes: videoCodes))
            enqueueDeletes(videoCodes: videoCodes, csrfToken: snapshot.csrfToken)
        case .idle, .loading, .failed:
            return
        }
    }

    private func enqueueDeletes(videoCodes: [String], csrfToken: String?) {
        guard !videoCodes.isEmpty else { return }
        actionErrorMessage = nil
        let feature = feature
        let previousTask = mutationTask
        mutationTask = Task { [weak self] in
            await previousTask?.value
            guard !Task.isCancelled else { return }
            do {
                for videoCode in videoCodes {
                    try Task.checkCancellation()
                    _ = try await feature.remove(videoCode: videoCode, csrfToken: csrfToken)
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self, !Task.isCancelled else { return }
                CloudflareChallengeCenter.requestChallengeIfNeeded(for: error)
                self.actionErrorMessage = ErrorMessage.userFriendly(error)
                self.load()
            }
        }
    }

    override func fetchPage(page: Int32, appendingTo existingSnapshot: OnlineWatchHistoryScreenSnapshot?) async throws -> OnlineWatchHistoryScreenSnapshot {
        let snapshot: OnlineWatchHistorySnapshot
        switch sortMode {
        case .latest:
            snapshot = try await feature.loadLatest(page: page)
        case .popular:
            snapshot = try await feature.loadPopular(page: page)
        case .oldest:
            snapshot = try await feature.loadOldest(page: page)
        }

        try Task.checkCancellation()
        if snapshot.authRequired {
            throw PaginationError.authenticationRequired(String(localized: "online_history.auth.required"))
        }

        if existingSnapshot == nil {
            deletedVideoCodes.removeAll()
            return OnlineWatchHistoryScreenSnapshot(snapshot, appendingTo: nil)
        }
        let latestExisting: OnlineWatchHistoryScreenSnapshot? = {
            if case .loadingMore(let current) = state { return current }
            return existingSnapshot
        }()
        let merged = OnlineWatchHistoryScreenSnapshot(snapshot, appendingTo: latestExisting)
        return deletedVideoCodes.isEmpty ? merged : merged.removing(videoCodes: Array(deletedVideoCodes))
    }
}

struct OnlineWatchHistoryScreenSnapshot: PaginatedSnapshot {
    let page: Int32
    let hasNext: Bool
    let csrfToken: String?
    let videos: [OnlineWatchHistoryRow]
    let loadMoreError: String?

    var lastItemID: String? { videos.last?.id }

    init(_ snapshot: OnlineWatchHistorySnapshot, appendingTo existingSnapshot: OnlineWatchHistoryScreenSnapshot? = nil) {
        page = snapshot.page
        hasNext = snapshot.hasNext
        csrfToken = snapshot.csrfToken ?? existingSnapshot?.csrfToken

        let videoCount = Int(snapshot.videoCount())
        let newVideos: [OnlineWatchHistoryRow] = (0..<videoCount).compactMap { index in
            guard let video = snapshot.videoAt(index: Int32(index)) else {
                return nil
            }
            return OnlineWatchHistoryRow(
                videoCode: video.videoCode,
                title: video.title,
                coverUrl: video.coverUrl,
                duration: video.duration,
                views: video.views,
                artist: video.artist,
                uploadTime: video.uploadTime
            )
        }

        videos = mergeByIdentifiable(existingSnapshot?.videos ?? [], with: newVideos)
        loadMoreError = nil
    }

    private init(
        page: Int32,
        hasNext: Bool,
        csrfToken: String?,
        videos: [OnlineWatchHistoryRow],
        loadMoreError: String?
    ) {
        self.page = page
        self.hasNext = hasNext
        self.csrfToken = csrfToken
        self.videos = videos
        self.loadMoreError = loadMoreError
    }

    func withLoadMoreError(_ message: String) -> OnlineWatchHistoryScreenSnapshot {
        OnlineWatchHistoryScreenSnapshot(
            page: page,
            hasNext: hasNext,
            csrfToken: csrfToken,
            videos: videos,
            loadMoreError: message
        )
    }

    func removing(videoCodes: [String]) -> OnlineWatchHistoryScreenSnapshot {
        OnlineWatchHistoryScreenSnapshot(
            page: page,
            hasNext: hasNext,
            csrfToken: csrfToken,
            videos: videos.filter { !videoCodes.contains($0.videoCode) },
            loadMoreError: loadMoreError
        )
    }
}

struct OnlineWatchHistoryRow: Identifiable {
    let videoCode: String
    let title: String
    let coverUrl: String?
    let duration: String?
    let views: String?
    let artist: String?
    let uploadTime: String?

    var id: String { videoCode }

    var metadata: String {
        [artist, uploadTime, duration, views]
            .compactMap { value in
                guard let value, !value.isEmpty else { return nil }
                return value
            }
            .joined(separator: " · ")
    }
}
