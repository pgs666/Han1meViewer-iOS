import Foundation
import ImageIO
import UIKit
import Han1meShared

enum DownloadRequestHeaders {
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    static func apply(to request: inout URLRequest) {
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(AppDomain.currentHomeURL, forHTTPHeaderField: "Referer")
    }
}

/// Thread-safe in-memory cache of decoded local download cover thumbnails so
/// `DownloadsView` never performs synchronous disk I/O inside `body`.
final class DownloadCoverCache {
    static let shared = DownloadCoverCache()

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 100
        return c
    }()

    func cachedImage(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: UIImage, for key: String) {
        cache.setObject(image, forKey: key as NSString)
    }

    func remove(for key: String) {
        cache.removeObject(forKey: key as NSString)
    }

    func loadFromDisk(key: String, url: URL) async -> UIImage? {
        if let existing = cachedImage(for: key) {
            return existing
        }
        let decoded = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url),
                  let image = UIImage(data: data) else {
                return nil
            }
            return image
        }.value
        if let decoded {
            store(decoded, for: key)
        }
        return decoded
    }
}

@MainActor
final class DownloadCoverLoader {
    private var tasks: [String: Task<Void, Never>] = [:]

    func schedule(
        item: DownloadItem,
        isStillPresent: @escaping @MainActor () -> Bool,
        onSaved: @escaping @MainActor () -> Void
    ) {
        let key = "\(item.videoCode)|\(item.quality)"
        guard tasks[key] == nil,
              let coverUrl = item.coverUrl,
              let url = URL(string: coverUrl) else { return }

        let destination = DownloadFileStore.coverURL(videoCode: item.videoCode, quality: item.quality)
        let videoCode = item.videoCode
        let quality = item.quality

        tasks[key] = Task { [weak self] in
            defer { self?.tasks[key] = nil }
            do {
                var request = URLRequest(url: url)
                DownloadRequestHeaders.apply(to: &request)
                let (data, response) = try await URLSession.shared.data(for: request)
                try Task.checkCancellation()
                if let http = response as? HTTPURLResponse,
                   !(200...299).contains(http.statusCode) {
                    throw URLError(.badServerResponse)
                }
                guard !data.isEmpty, isStillPresent() else { return }

                let savedImage = try await Task.detached(priority: .utility) { () -> UIImage? in
                    guard CGImageSourceCreateWithData(data as CFData, nil) != nil else { return nil }
                    try data.write(to: destination, options: .atomic)
                    return UIImage(data: data)
                }.value
                guard let savedImage, !Task.isCancelled, isStillPresent() else { return }

                DownloadCoverCache.shared.store(savedImage, for: key)
                AppLogger.log("download cover saved v=\(videoCode) q=\(quality)")
                onSaved()
            } catch is CancellationError {
                return
            } catch {
                AppLogger.log("download cover failed v=\(videoCode) q=\(quality): errorCode=\((error as NSError).code)")
            }
        }
    }

    func cancel(key: String) {
        tasks[key]?.cancel()
        tasks[key] = nil
    }
}
