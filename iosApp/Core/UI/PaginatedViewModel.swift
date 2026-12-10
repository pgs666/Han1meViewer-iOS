import SwiftUI

protocol PaginatedSnapshot {
    var page: Int32 { get }
    var hasNext: Bool { get }
    var loadMoreError: String? { get }
    var lastItemID: String? { get }
    func withLoadMoreError(_ message: String) -> Self
}

enum PaginationError: Error {
    case authenticationRequired(String)
}

@MainActor
class PaginatedViewModel<S: PaginatedSnapshot>: ObservableObject {
    enum State {
        case idle
        case loading
        case loaded(S)
        case loadingMore(S)
        case failed(String)
    }

    @Published var state: State = .idle

    private var loadTask: Task<Void, Never>?
    private var requestGeneration = 0

    deinit {
        loadTask?.cancel()
    }

    func load() {
        cancelLoading()
        state = .loading
        startLoad(page: 1, appendingTo: nil)
    }

    func refresh() async {
        guard !Task.isCancelled else { return }
        cancelLoading()
        // Keep the displayed rows during refresh. Only later pages merge with them.
        switch state {
        case .loaded: break
        default: state = .loading
        }
        let task = startLoad(page: 1, appendingTo: nil)
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func loadIfNeeded() {
        if case .idle = state { load() }
    }

    func loadMoreIfNeeded(currentItemID: String?) {
        guard loadTask == nil, case .loaded(let snapshot) = state,
              snapshot.hasNext, snapshot.lastItemID == currentItemID else { return }
        state = .loadingMore(snapshot)
        startLoad(page: snapshot.page + 1, appendingTo: snapshot)
    }

    func cancelLoading() {
        requestGeneration += 1
        loadTask?.cancel()
        loadTask = nil
        clearLoadingState()
    }

    private func clearLoadingState() {
        switch state {
        case .loading:
            state = .idle
        case .loadingMore(let snapshot):
            state = .loaded(snapshot)
        case .idle, .loaded, .failed:
            break
        }
    }

    func resetPaginationToIdle() {
        cancelLoading()
        state = .idle
    }

    @discardableResult
    private func startLoad(page: Int32, appendingTo existing: S?) -> Task<Void, Never> {
        let generation = requestGeneration
        let task = Task { [weak self] in
            defer {
                if let self, self.requestGeneration == generation {
                    self.loadTask = nil
                }
            }
            do {
                let snapshot = try await CloudflareRetryCenter.retryOnCloudflare { [weak self] in
                    guard let self, self.requestGeneration == generation else { throw CancellationError() }
                    return try await self.fetchPage(page: page, appendingTo: existing)
                }
                try Task.checkCancellation()
                guard let self, self.requestGeneration == generation else { return }
                self.state = .loaded(snapshot)
            } catch {
                guard let self, self.requestGeneration == generation else { return }
                if Task.isCancelled {
                    self.clearLoadingState()
                    return
                }
                AppLogger.log("page load failed page=\(page)")
                if case PaginationError.authenticationRequired(let message) = error {
                    self.state = .failed(message)
                } else if existing != nil {
                    let latest: S? = {
                        switch self.state {
                        case .loadingMore(let current), .loaded(let current):
                            return current
                        default:
                            return existing
                        }
                    }()
                    if let latest {
                        self.state = .loaded(latest.withLoadMoreError(ErrorMessage.userFriendly(error)))
                    } else {
                        self.state = .failed(ErrorMessage.userFriendly(error))
                    }
                } else {
                    self.state = .failed(ErrorMessage.userFriendly(error))
                }
            }
        }
        loadTask = task
        return task
    }

    func fetchPage(page: Int32, appendingTo existingSnapshot: S?) async throws -> S {
        fatalError("Subclasses must override fetchPage")
    }
}

extension PaginatedViewModel.State {
    var isLoading: Bool {
        switch self {
        case .loading, .loadingMore:
            return true
        case .idle, .loaded, .failed:
            return false
        }
    }
}
