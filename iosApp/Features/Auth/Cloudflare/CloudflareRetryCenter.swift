import Foundation
import Han1meShared

struct CloudflareChallengeFailure: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

@MainActor
enum CloudflareRetryCenter {
    private static var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]

    private static func waitForResolution(url: URL) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let needsPresentation = waiters.isEmpty
                waiters[id] = continuation
                if needsPresentation {
                    CloudflareChallengeCenter.requestChallenge(url: url)
                }
            }
        } onCancel: {
            Task { @MainActor in
                waiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
            }
        }
    }

    static func signalResolved() {
        CloudflareRetryHandler.shared.signalResolved()
        finishWaiters(with: .success(()))
    }

    static func signalFailed(reason: String) {
        CloudflareRetryHandler.shared.signalFailed(reason: reason)
        finishWaiters(with: .failure(CloudflareChallengeFailure(reason: reason)))
    }

    private static func finishWaiters(with result: Result<Void, Error>) {
        let pending = waiters
        waiters.removeAll()
        for continuation in pending.values {
            continuation.resume(with: result)
        }
    }

    static func retryOnCloudflare<T>(
        challengeURL: URL? = nil,
        block: @MainActor () async throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        do {
            return try await block()
        } catch {
            try Task.checkCancellation()
            guard DomainErrorCode.isCloudflare(error),
                  let url = challengeURL ?? URL(string: AppDomain.currentHomeURL) else { throw error }
            try await waitForResolution(url: url)
        }

        try Task.checkCancellation()
        return try await block()
    }
}
