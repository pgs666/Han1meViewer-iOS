import Foundation

enum CloudflareChallengeCenter {
    static let requestNotification = Notification.Name("Han1meViewerCloudflareChallengeRequested")
    static let urlKey = "url"

    static func requestChallengeIfNeeded(for error: Error, url: URL? = nil) {
        guard DomainErrorCode.isCloudflare(error) else { return }
        if let url {
            DispatchQueue.main.async { requestChallenge(url: url) }
        } else {
            requestChallenge()
        }
    }

    static func requestChallenge() {
        guard let url = URL(string: AppDomain.currentHomeURL) else {
            return
        }
        DispatchQueue.main.async { requestChallenge(url: url) }
    }

    @MainActor
    static func requestChallenge(url: URL) {
        NotificationCenter.default.post(
            name: requestNotification,
            object: nil,
            userInfo: [urlKey: url]
        )
    }
}
