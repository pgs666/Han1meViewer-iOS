import Foundation
import Han1meShared

/// Coordinates foreground URLSession transfers, persistence, and the
/// observable download list. File paths, cover loading, queue selection,
/// and expired-URL resolution live in dedicated collaborators.
///
/// Security note: downloads hit the site's public CDN URLs over HTTPS
/// using the same UA as the player; no auth tokens are transmitted to any
/// third party.
@MainActor
final class DownloadManager: NSObject, ObservableObject {
    static let shared = DownloadManager()

    /// Published task list, newest first. Reloaded from the store after
    /// every mutation; progress ticks patch entries in place.
    @Published private(set) var items: [DownloadUIItem] = []

    private var environment: SharedAppEnvironment?
    private var store: DownloadStore?
    private let coverLoader = DownloadCoverLoader()
    private let urlRefresher = DownloadURLRefresher()

    /// videoCode|quality -> in-flight task.
    private var activeTasks: [String: URLSessionDownloadTask] = [:]
    /// Per-item generation counter incremented on enqueue/pause/resume/delete
    /// so async `cancel(byProducingResumeData:)` callbacks never overwrite a
    /// newer action for the same `(videoCode, quality)`.
    private var itemGenerations: [String: Int] = [:]

    /// videoCode|quality -> number of CDN-link-expiry refetch attempts so
    /// far. Capped at `maxRefetchAttempts` to avoid an infinite
    /// fail→refetch→requeue→fail loop when a URL is permanently dead.
    private var refetchCounts: [String: Int] = [:]
    private let maxRefetchAttempts = 2

    /// Per-item timestamp of the last SQLite progress persist, keeping disk
    /// writes sparse (~0.5 Hz) while the in-memory `items` array updates
    /// smoothly at ~4 Hz.
    private var lastProgressPersistTime: [String: CFAbsoluteTime] = [:]
    private static let progressPersistInterval: CFAbsoluteTime = 2.0

    /// Serial background queue for playback-position persistence so video
    /// playback progress ticks never block the main thread.
    private let playbackPersistQueue = DispatchQueue(label: "com.han1me.download-playback-persist")
    private var lastSavedPlaybackMillis: [String: Int64] = [:]

    /// Dedicated delegate so the URLSession callbacks (which arrive on a
    /// background queue) run on a `nonisolated` type that holds only a
    /// `weak` reference to this `@MainActor` manager. That makes it
    /// impossible — by construction, enforced at compile time — to touch
    /// the store / activeTasks / refetchCounts off the main actor: the
    /// delegate can only reach them through the manager's `@MainActor`
    /// handler methods below.
    private lazy var sessionDelegate = DownloadSessionDelegate(manager: self)

    private lazy var session: URLSession = {
        // FIX: previously URLSessionConfiguration.background(withIdentifier:),
        // but on iOS 16 (esp. sideloaded IPAs) the sandbox extension that
        // would let our app read nsurlsessiond's temp file in
        // didFinishDownloadingTo is not granted — copyItem fails with
        // NSCocoaErrorDomain#257 (read-no-permission) and the file is
        // lost. Switch to a foreground session: the download runs in our
        // own process and the temp file lands in this app's sandbox,
        // sidestepping the cross-sandbox dance entirely.
        // Trade-off: downloads pause when the app is suspended long
        // enough; resumes when the user re-opens it. Acceptable for the
        // interactive video-download use case.
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        return URLSession(configuration: config, delegate: sessionDelegate, delegateQueue: nil)
    }()

    private var maxConcurrent: Int {
        max(1, Int(environment?.preferences().maxConcurrentDownloads.get() ?? 2))
    }

    private override init() {
        super.init()
    }

    /// Wire up the shared environment. Foreground session tasks only live for
    /// the current process; persisted orphan rows are re-queued below.
    func configure(environment: SharedAppEnvironment) {
        guard self.environment == nil else { return }
        self.environment = environment
        self.store = environment.downloadStore()
        urlRefresher.configure(videoFeature: environment.videoFeature())
        guard let store = self.store else { return }
        let rows = store.all()
        // Anything left 'downloading' in the DB at cold launch has no live
        // foreground URLSession task; reset to queued before scheduling.
        var didReset = false
        for row in rows where row.state == Int32(DownloadState.downloading.rawValue) {
            store.updateState(videoCode: row.videoCode, quality: row.quality, state: Int32(DownloadState.queued.rawValue))
            didReset = true
        }
        let currentRows = didReset ? store.all() : rows
        applyRows(currentRows)
        restoreMissingCovers(from: currentRows)
        backfillFinishedSizesIfNeeded(from: currentRows)
        if currentRows.contains(where: { $0.state == Int32(DownloadState.queued.rawValue) }) {
            startNextIfPossible()
        }
    }

    func notifyConcurrencySettingChanged() {
        startNextIfPossible()
    }

    // MARK: - Public actions

    func enqueue(videoCode: String, quality: String, title: String, coverUrl: String?, remoteUrl: String) {
        guard let store else { return }
        let key = "\(videoCode)|\(quality)"
        itemGenerations[key, default: 0] += 1
        if let active = activeTasks.removeValue(forKey: key) {
            active.cancel()
        }
        refetchCounts[key] = nil
        lastProgressPersistTime[key] = nil
        let resumeURL = DownloadFileStore.resumeDataURL(videoCode: videoCode, quality: quality)
        try? FileManager.default.removeItem(at: resumeURL)
        let localPath = DownloadFileStore.videoURL(videoCode: videoCode, quality: quality).path
        // Already present? Re-queue it (e.g. retry a failed one).
        let existing = store.find(videoCode: videoCode, quality: quality)
        let item = DownloadItem(
            videoCode: videoCode,
            quality: quality,
            title: title,
            coverUrl: coverUrl,
            remoteUrl: remoteUrl,
            localPath: localPath,
            totalBytes: existing?.totalBytes ?? 0,
            downloadedBytes: 0,
            state: Int32(DownloadState.queued.rawValue),
            addedAtEpochMillis: existing?.addedAtEpochMillis ?? Int64(Date().timeIntervalSince1970 * 1000),
            playbackPositionMillis: existing?.playbackPositionMillis ?? 0
        )
        store.upsert(item: item)
        scheduleCoverDownload(for: item)
        AppLogger.log("download enqueue v=\(videoCode) q=\(quality)")
        reloadItems()
        startNextIfPossible()
    }

    /// Persist the local-playback resume position for a downloaded item off the
    /// main thread, throttled to >= 5s deltas unless forced (e.g. reset to 0).
    func updatePlaybackPosition(videoCode: String, quality: String, positionMillis: Int64, force: Bool = false) {
        guard let store else { return }
        let clamped = max(0, positionMillis)
        let key = "\(videoCode)|\(quality)"
        if !force, clamped > 0, let last = lastSavedPlaybackMillis[key], abs(clamped - last) < 5_000 {
            return
        }
        lastSavedPlaybackMillis[key] = clamped
        playbackPersistQueue.async {
            store.updatePlaybackPosition(videoCode: videoCode, quality: quality, positionMillis: clamped)
        }
    }

    /// Resume position (ms) previously saved for local playback, 0 if none.
    func playbackPosition(videoCode: String, quality: String) -> Int64 {
        let key = "\(videoCode)|\(quality)"
        if let cached = lastSavedPlaybackMillis[key] {
            return cached
        }
        let value = store?.find(videoCode: videoCode, quality: quality)?.playbackPositionMillis ?? 0
        lastSavedPlaybackMillis[key] = value
        return value
    }

    func pause(_ item: DownloadUIItem) {
        let key = item.id
        let generation = (itemGenerations[key] ?? 0) + 1
        itemGenerations[key] = generation
        lastProgressPersistTime[key] = nil
        guard let task = activeTasks.removeValue(forKey: key) else {
            setState(item, .paused)
            return
        }
        setState(item, .paused)
        startNextIfPossible()
        let videoCode = item.videoCode
        let quality = item.quality
        task.cancel(byProducingResumeData: { [weak self] data in
            guard let data else { return }
            Task { @MainActor in
                guard let self, self.itemGenerations[key] == generation else { return }
                DownloadFileStore.saveResumeData(data, videoCode: videoCode, quality: quality)
            }
        })
    }

    func resume(_ item: DownloadUIItem) {
        itemGenerations[item.id, default: 0] += 1
        refetchCounts[item.id] = nil
        lastProgressPersistTime[item.id] = nil
        setState(item, .queued)
        startNextIfPossible()
    }

    func delete(_ item: DownloadUIItem) {
        itemGenerations[item.id, default: 0] += 1
        if let task = activeTasks.removeValue(forKey: item.id) {
            task.cancel()
        }
        refetchCounts[item.id] = nil
        lastProgressPersistTime[item.id] = nil
        lastSavedPlaybackMillis[item.id] = nil
        coverLoader.cancel(key: item.id)
        DownloadCoverCache.shared.remove(for: item.id)
        let videoCode = item.videoCode
        let quality = item.quality
        let fm = FileManager.default
        try? fm.removeItem(at: DownloadFileStore.resumeDataURL(videoCode: videoCode, quality: quality))
        try? fm.removeItem(at: DownloadFileStore.coverURL(videoCode: videoCode, quality: quality))
        let videoURL = DownloadFileStore.videoURL(videoCode: videoCode, quality: quality)
        let stagedTrashURL = DownloadFileStore.downloadsRoot()
            .appendingPathComponent(".\(UUID().uuidString).deleting")
        if fm.fileExists(atPath: videoURL.path) {
            if (try? fm.moveItem(at: videoURL, to: stagedTrashURL)) != nil {
                Task.detached(priority: .utility) {
                    try? FileManager.default.removeItem(at: stagedTrashURL)
                }
            } else {
                try? fm.removeItem(at: videoURL)
            }
        }
        store?.delete(videoCode: videoCode, quality: quality)
        reloadItems()
        startNextIfPossible()
    }

    // MARK: - Scheduling

    private func startNextIfPossible() {
        guard let store else { return }
        while activeTasks.count < maxConcurrent {
            // Pick the oldest queued row that isn't already active.
            guard let next = DownloadScheduler.nextQueuedItem(
                from: store.all(),
                excluding: Set(activeTasks.keys)
            ) else { return }
            start(next)
        }
    }

    private func start(_ item: DownloadItem) {
        let key = "\(item.videoCode)|\(item.quality)"
        let task: URLSessionDownloadTask
        if let resumeData = DownloadFileStore.consumeResumeData(videoCode: item.videoCode, quality: item.quality) {
            task = session.downloadTask(withResumeData: resumeData)
        } else {
            guard let url = URL(string: item.remoteUrl) else {
                store?.updateState(videoCode: item.videoCode, quality: item.quality, state: Int32(DownloadState.failed.rawValue))
                reloadItems()
                return
            }
            var request = URLRequest(url: url)
            DownloadRequestHeaders.apply(to: &request)
            task = session.downloadTask(with: request)
        }
        task.taskDescription = key
        activeTasks[key] = task
        store?.updateState(videoCode: item.videoCode, quality: item.quality, state: Int32(DownloadState.downloading.rawValue))
        reloadItems()
        task.resume()
    }

    // MARK: - Persistent covers & finished file sizes

    private func restoreMissingCovers(from rows: [DownloadItem]) {
        guard !rows.isEmpty else { return }
        let itemsToCheck = rows.map { ($0, DownloadFileStore.coverURL(videoCode: $0.videoCode, quality: $0.quality)) }
        Task.detached(priority: .utility) { [weak self] in
            let missing = itemsToCheck.compactMap { item, url -> DownloadItem? in
                FileManager.default.fileExists(atPath: url.path) ? nil : item
            }
            guard !missing.isEmpty else { return }
            await MainActor.run {
                guard let self else { return }
                for item in missing {
                    self.scheduleCoverDownload(for: item)
                }
            }
        }
    }

    /// Backfills accurate byte sizes for legacy finished downloads whose stored
    /// `totalBytes` is 0, without touching the filesystem inside `DownloadsView.body`.
    private func backfillFinishedSizesIfNeeded(from rows: [DownloadItem]) {
        let missingSize = rows.filter {
            $0.state == Int32(DownloadState.finished.rawValue) && $0.totalBytes <= 0
        }
        guard !missingSize.isEmpty else { return }
        let entries = missingSize.map {
            ($0.videoCode, $0.quality, DownloadFileStore.videoURL(videoCode: $0.videoCode, quality: $0.quality))
        }
        Task.detached(priority: .utility) { [weak self] in
            var sizes: [(String, String, Int64)] = []
            for (code, quality, url) in entries {
                if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init), size > 0 {
                    sizes.append((code, quality, size))
                }
            }
            guard !sizes.isEmpty else { return }
            await MainActor.run {
                guard let self, let store = self.store else { return }
                for (code, quality, size) in sizes {
                    guard let idx = self.items.firstIndex(where: { $0.videoCode == code && $0.quality == quality }),
                          self.items[idx].state == .finished else { continue }
                    store.updateProgress(
                        videoCode: code,
                        quality: quality,
                        downloadedBytes: size,
                        totalBytes: size,
                        state: Int32(DownloadState.finished.rawValue)
                    )
                    self.items[idx].totalBytes = size
                    self.items[idx].downloadedBytes = size
                }
            }
        }
    }

    private func scheduleCoverDownload(for item: DownloadItem) {
        coverLoader.schedule(
            item: item,
            isStillPresent: { [weak self] in
                self?.store?.find(videoCode: item.videoCode, quality: item.quality) != nil
            },
            onSaved: { [weak self] in self?.reloadItems() }
        )
    }

    // MARK: - URL re-fetch (CDN link expiry fallback)

    /// Re-resolves the video page to get a fresh CDN URL for the given
    /// quality, updates the stored remote_url, and re-queues. Used when a
    /// download fails (e.g. the cached URL's token expired during a long
    /// pause).
    private func refetchAndRequeue(_ key: String) {
        guard let store else { return }
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        let (videoCode, quality) = (parts[0], parts[1])
        Task {
            defer { startNextIfPossible() }
            let freshURL = try? await urlRefresher.freshURL(videoCode: videoCode, quality: quality)
            // A pause, deletion or new transfer may have happened during the lookup.
            guard activeTasks[key] == nil,
                  store.find(videoCode: videoCode, quality: quality)?.state == Int32(DownloadState.downloading.rawValue)
            else { return }
            if let freshURL {
                store.updateRemoteUrl(videoCode: videoCode, quality: quality, remoteUrl: freshURL)
                store.updateState(videoCode: videoCode, quality: quality, state: Int32(DownloadState.queued.rawValue))
            } else {
                store.updateState(videoCode: videoCode, quality: quality, state: Int32(DownloadState.failed.rawValue))
            }
            reloadItems()
        }
    }

    // MARK: - Store sync

    private func setState(_ item: DownloadUIItem, _ state: DownloadState) {
        store?.updateState(videoCode: item.videoCode, quality: item.quality, state: Int32(state.rawValue))
        reloadItems()
    }

    private func reloadItems() {
        guard let store else { return }
        applyRows(store.all())
    }

    private func applyRows(_ rows: [DownloadItem]) {
        items = rows.map { row in
            DownloadUIItem(
                videoCode: row.videoCode,
                quality: row.quality,
                title: row.title,
                coverUrl: row.coverUrl,
                localPath: row.localPath,
                totalBytes: row.totalBytes,
                downloadedBytes: row.downloadedBytes,
                state: DownloadState(rawValue: Int(row.state)) ?? .queued,
                addedAtEpochMillis: row.addedAtEpochMillis
            )
        }
    }

}

// MARK: - MainActor handlers (called from the URLSession delegate queue)

extension DownloadManager {
    /// Progress tick. MainActor-only; patches the matching UI item in place
    /// and throttles SQLite persistence so downloads never stall the main thread.
    func handleProgress(
        key: String,
        taskIdentifier: Int,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard activeTasks[key]?.taskIdentifier == taskIdentifier else { return }
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        let safeTotal = max(totalBytesExpectedToWrite, 0)
        if let idx = items.firstIndex(where: { $0.id == key }) {
            if items[idx].downloadedBytes != totalBytesWritten ||
                items[idx].totalBytes != safeTotal ||
                items[idx].state != .downloading {
                items[idx].downloadedBytes = totalBytesWritten
                items[idx].totalBytes = safeTotal
                items[idx].state = .downloading
            }
        }

        let now = CFAbsoluteTimeGetCurrent()
        let shouldPersist: Bool
        if let last = lastProgressPersistTime[key] {
            shouldPersist = (now - last) >= Self.progressPersistInterval
        } else {
            shouldPersist = true
        }
        if shouldPersist {
            lastProgressPersistTime[key] = now
            store?.updateProgress(
                videoCode: parts[0],
                quality: parts[1],
                downloadedBytes: totalBytesWritten,
                totalBytes: safeTotal,
                state: Int32(DownloadState.downloading.rawValue)
            )
        }
    }

    /// Task completion. MainActor-only.
    func handleCompletion(
        key: String,
        taskIdentifier: Int,
        httpStatus: Int?,
        result: Result<Int64, Error>
    ) {
        guard activeTasks[key]?.taskIdentifier == taskIdentifier else { return }
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        activeTasks[key] = nil
        lastProgressPersistTime[key] = nil
        defer { startNextIfPossible() }
        switch result {
        case .failure(let failure):
            let error = failure as NSError
            // Explicit user-cancel produced resume data → already paused;
            // don't overwrite that state.
            if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled {
                return
            }
            // Only a CDN-link-expiry-class failure warrants re-resolving
            // the video page. Other failures (no network, etc.) just fail
            // so we don't loop. Cap refetches per item.
            let count = refetchCounts[key] ?? 0
            if DownloadURLRefresher.isLinkExpiry(status: httpStatus, error: error) && count < maxRefetchAttempts {
                refetchCounts[key] = count + 1
                AppLogger.log("download link-expiry v=\(parts[0]) q=\(parts[1]) status=\(httpStatus ?? -1) attempt=\(count + 1); refetching")
                refetchAndRequeue(key)
            } else {
                AppLogger.log("download failed v=\(parts[0]) q=\(parts[1]) status=\(httpStatus ?? -1) error=\(error.domain)#\(error.code); giving up")
                store?.updateState(
                    videoCode: parts[0],
                    quality: parts[1],
                    state: Int32(DownloadState.failed.rawValue)
                )
                reloadItems()
            }
        case .success(let installedSize):
            AppLogger.log("download finished v=\(parts[0]) q=\(parts[1])")
            refetchCounts[key] = nil
            if installedSize > 0 {
                store?.updateProgress(
                    videoCode: parts[0],
                    quality: parts[1],
                    downloadedBytes: installedSize,
                    totalBytes: installedSize,
                    state: Int32(DownloadState.finished.rawValue)
                )
            } else {
                store?.updateState(
                    videoCode: parts[0],
                    quality: parts[1],
                    state: Int32(DownloadState.finished.rawValue)
                )
            }
            reloadItems()
        }
    }

}
