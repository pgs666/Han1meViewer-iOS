import Foundation
import Han1meShared

@MainActor
final class UserVideoListViewModel: PaginatedViewModel<UserVideoListScreenSnapshot> {
    @Published var actionErrorMessage: String?

    private let loadPage: (Int32) async throws -> UserVideoListSnapshot
    private let removeVideo: ((String) async throws -> UserVideoListMutationSnapshot)?
    private var mutationTask: Task<Void, Never>?
    private var deletedVideoCodes = Set<String>()

    init(feature: UserVideoListFeature) {
        self.loadPage = { page in
            try await feature.load(page: page)
        }
        self.removeVideo = { videoCode in
            try await feature.remove(videoCode: videoCode)
        }
    }

    init(feature: PlaylistVideoListFeature) {
        self.loadPage = { page in
            try await feature.load(page: page)
        }
        self.removeVideo = nil
    }

    deinit {
        mutationTask?.cancel()
    }

    var canRemoveItems: Bool {
        removeVideo != nil
    }

    func delete(at offsets: IndexSet) {
        guard let removeVideo else { return }
        switch state {
        case .loaded(let snapshot):
            let videoCodes = offsets.map { snapshot.videos[$0].videoCode }
            deletedVideoCodes.formUnion(videoCodes)
            state = .loaded(snapshot.removing(videoCodes: videoCodes))
            enqueueDeletes(videoCodes: videoCodes, removeVideo: removeVideo)
        case .loadingMore(let snapshot):
            let videoCodes = offsets.map { snapshot.videos[$0].videoCode }
            deletedVideoCodes.formUnion(videoCodes)
            state = .loadingMore(snapshot.removing(videoCodes: videoCodes))
            enqueueDeletes(videoCodes: videoCodes, removeVideo: removeVideo)
        case .idle, .loading, .failed:
            return
        }
    }

    private func enqueueDeletes(
        videoCodes: [String],
        removeVideo: @escaping (String) async throws -> UserVideoListMutationSnapshot
    ) {
        guard !videoCodes.isEmpty else { return }
        actionErrorMessage = nil
        let previousTask = mutationTask
        mutationTask = Task { [weak self] in
            await previousTask?.value
            guard !Task.isCancelled else { return }
            do {
                for videoCode in videoCodes {
                    try Task.checkCancellation()
                    _ = try await removeVideo(videoCode)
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

    override func fetchPage(page: Int32, appendingTo existingSnapshot: UserVideoListScreenSnapshot?) async throws -> UserVideoListScreenSnapshot {
        let snapshot = try await loadPage(page)
        try Task.checkCancellation()
        if snapshot.authRequired {
            throw PaginationError.authenticationRequired(String(localized: "user_list.auth.required"))
        }
        if existingSnapshot == nil {
            deletedVideoCodes.removeAll()
            return UserVideoListScreenSnapshot(snapshot, appendingTo: nil)
        }
        let latestExisting: UserVideoListScreenSnapshot? = {
            if case .loadingMore(let current) = state { return current }
            return existingSnapshot
        }()
        let merged = UserVideoListScreenSnapshot(snapshot, appendingTo: latestExisting)
        return deletedVideoCodes.isEmpty ? merged : merged.removing(videoCodes: Array(deletedVideoCodes))
    }
}

struct UserVideoListScreenSnapshot: PaginatedSnapshot {
    let page: Int32
    let hasNext: Bool
    let listDescription: String?
    let videos: [UserVideoListRow]
    let loadMoreError: String?

    var lastItemID: String? { videos.last?.id }

    init(_ snapshot: UserVideoListSnapshot, appendingTo existingSnapshot: UserVideoListScreenSnapshot? = nil) {
        page = snapshot.page
        hasNext = snapshot.hasNext
        listDescription = snapshot.listDescription ?? existingSnapshot?.listDescription

        let videoCount = Int(snapshot.videoCount())
        let newVideos: [UserVideoListRow] = (0..<videoCount).compactMap { index in
            guard let video = snapshot.videoAt(index: Int32(index)) else {
                return nil
            }
            return UserVideoListRow(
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
        listDescription: String?,
        videos: [UserVideoListRow],
        loadMoreError: String?
    ) {
        self.page = page
        self.hasNext = hasNext
        self.listDescription = listDescription
        self.videos = videos
        self.loadMoreError = loadMoreError
    }

    func withLoadMoreError(_ message: String) -> UserVideoListScreenSnapshot {
        UserVideoListScreenSnapshot(
            page: page,
            hasNext: hasNext,
            listDescription: listDescription,
            videos: videos,
            loadMoreError: message
        )
    }

    func removing(videoCodes: [String]) -> UserVideoListScreenSnapshot {
        let removed = Set(videoCodes)
        return UserVideoListScreenSnapshot(
            page: page,
            hasNext: hasNext,
            listDescription: listDescription,
            videos: videos.filter { !removed.contains($0.videoCode) },
            loadMoreError: loadMoreError
        )
    }
}

struct UserVideoListRow: Identifiable {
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
