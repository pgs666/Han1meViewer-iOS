import Foundation

protocol ObservableObject {}
@propertyWrapper struct Published<Value> { var wrappedValue: Value }
#if os(Linux)
extension String { init(localized key: String) { self = key } }
#endif

enum AppLogger { static func log(_ message: String) {} }
enum AppDomain { static let currentHomeURL = "https://example.invalid" }
@MainActor enum CloudflareChallengeCenter {
    static var requests = 0
    static func requestChallenge(url: URL) { requests += 1 }
}

private struct Snapshot: PaginatedSnapshot {
    let page: Int32
    var rows: [String]
    var loadMoreError: String?
    var lastItemID: String? { rows.last }
    var hasNext: Bool { true }
    func withLoadMoreError(_ message: String) -> Self {
        var copy = self
        copy.loadMoreError = message
        return copy
    }
}

@MainActor private final class Model: PaginatedViewModel<Snapshot> {
    var pages: [Int32] = []
    var blocked = false
    var fetchError: Error?
    var loaded: Snapshot? {
        if case .loaded(let snapshot) = state { return snapshot }
        return nil
    }

    override func fetchPage(page: Int32, appendingTo existingSnapshot: Snapshot?) async throws -> Snapshot {
        pages.append(page)
        if let fetchError { throw fetchError }
        if blocked {
            throw NSError(domain: "test", code: 403, userInfo: [NSLocalizedDescriptionKey: "[cloudflare] blocked"])
        }
        return Snapshot(page: page, rows: (existingSnapshot?.rows ?? []) + ["row-\(pages.count)"])
    }
}

@main enum PaginationRegression {
    @MainActor private static func until(_ predicate: () -> Bool, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !predicate() {
            precondition(Date() < deadline, "Timed out at line \(line)")
            await Task.yield()
        }
    }

    @MainActor static func main() async {
        let vm = Model()
        await vm.refresh()
        vm.blocked = true
        vm.loadMoreIfNeeded(currentItemID: "row-1")
        await until { CloudflareChallengeCenter.requests == 1 }
        precondition(CloudflareRetryCenter.hasPendingReads)
        vm.blocked = false
        CloudflareRetryCenter.signalResolved()
        precondition(!CloudflareRetryCenter.hasPendingReads)
        await until { vm.loaded?.page == 2 }
        precondition(vm.pages == [1, 2, 2] && vm.loaded?.rows == ["row-1", "row-3"])

        await vm.refresh()
        precondition(vm.loaded?.page == 1 && vm.loaded?.rows == ["row-4"])
        vm.blocked = true
        vm.loadMoreIfNeeded(currentItemID: "row-4")
        await until { CloudflareChallengeCenter.requests == 2 }
        CloudflareRetryCenter.signalFailed(reason: "Cloudflare challenge dismissed")
        await until { vm.loaded?.loadMoreError == "Cloudflare challenge dismissed" }
        precondition(vm.loaded?.rows == ["row-4"] && vm.pages.last == 2)

        // An immediate second challenge after resolution is a terminal failure.
        vm.loadMoreIfNeeded(currentItemID: "row-4")
        await until { CloudflareChallengeCenter.requests == 3 }
        CloudflareRetryCenter.signalResolved()
        await until { vm.loaded?.loadMoreError == String(localized: "error.cloudflare") }
        precondition(CloudflareChallengeCenter.requests == 3 && vm.pages.suffix(2) == [2, 2])

        // Cancelling one waiter leaves other consumers of this challenge intact.
        vm.loadMoreIfNeeded(currentItemID: "row-4")
        await until { CloudflareChallengeCenter.requests == 4 }
        let other = Model()
        other.blocked = true
        let refresh = Task { await other.refresh() }
        await until { !other.pages.isEmpty }
        refresh.cancel()
        await refresh.value
        guard case .idle = other.state else { fatalError("cancelled first-page spinner") }
        vm.blocked = false
        CloudflareRetryCenter.signalResolved()
        await until { vm.loaded?.page == 2 }
        precondition(other.pages == [1] && CloudflareChallengeCenter.requests == 4)

        // A newer first page supersedes a pending append and cannot be overwritten.
        vm.blocked = true
        vm.loadMoreIfNeeded(currentItemID: vm.loaded?.lastItemID)
        await until { CloudflareChallengeCenter.requests == 5 }
        vm.blocked = false
        await vm.refresh()
        let pages = vm.pages
        CloudflareRetryCenter.signalResolved()
        await Task.yield()
        precondition(vm.pages == pages && vm.loaded?.page == 1 && vm.loaded?.rows.count == 1)

        // A failed refresh is a first-page error, even with old rows on screen.
        vm.blocked = true
        let failedRefresh = Task { await vm.refresh() }
        await until { CloudflareChallengeCenter.requests == 6 }
        CloudflareRetryCenter.signalFailed(reason: "dismissed")
        await failedRefresh.value
        guard case .failed("dismissed") = vm.state else { fatalError("missing first-page failure") }
        let failedRetry = Task { await vm.refresh() }
        await until { CloudflareChallengeCenter.requests == 7 }
        vm.fetchError = NSError(domain: "test", code: 500, userInfo: [NSLocalizedDescriptionKey: "retry failed"])
        CloudflareRetryCenter.signalResolved()
        await failedRetry.value
        guard case .failed("retry failed") = vm.state else { fatalError("lost retried request error") }

        // CloudflareChallengeFailure must not loop back into isCloudflare, and
        // plain 403 / forbidden messages must not be misclassified as Cloudflare.
        precondition(!DomainErrorCode.isCloudflare(CloudflareChallengeFailure(reason: "Cloudflare 验证已取消")))
        let network403 = NSError(domain: "test", code: 403, userInfo: [NSLocalizedDescriptionKey: "[network:403] Access denied"])
        precondition(!DomainErrorCode.isCloudflare(network403))
        precondition(ErrorMessage.userFriendly(network403) == String(localized: "error.network"))
        let rawForbidden = NSError(domain: "test", code: 403, userInfo: [NSLocalizedDescriptionKey: "HTTP 403 Forbidden"])
        precondition(ErrorMessage.userFriendly(rawForbidden) != String(localized: "error.cloudflare"))

        print("Pagination regression checks passed")
    }
}
