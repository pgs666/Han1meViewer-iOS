import Foundation

/// Runs on the URLSession delegate queue and forwards state mutations to the
/// main-actor-isolated download manager.
final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate {
    private weak var manager: DownloadManager?
    // URLSession delivers both callbacks on the same serial delegate queue.
    private var installResults: [Int: Result<Void, Error>] = [:]

    init(manager: DownloadManager) {
        self.manager = manager
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let key = downloadTask.taskDescription else { return }
        Task { @MainActor [weak manager] in
            manager?.handleProgress(
                key: key,
                totalBytesWritten: totalBytesWritten,
                totalBytesExpectedToWrite: totalBytesExpectedToWrite
            )
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let key = downloadTask.taskDescription else { return }
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        let dest = DownloadFileStore.videoURL(videoCode: parts[0], quality: parts[1])
        let didStart = location.startAccessingSecurityScopedResource()
        defer { if didStart { location.stopAccessingSecurityScopedResource() } }
        installResults[downloadTask.taskIdentifier] = Result {
            try DownloadFileStore.installVideo(from: location, response: downloadTask.response, to: dest)
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let key = task.taskDescription else { return }
        let httpStatus = (task.response as? HTTPURLResponse)?.statusCode
        let install = installResults.removeValue(forKey: task.taskIdentifier) ?? .failure(URLError(.cannotCreateFile))
        let result = error.map { Result<Void, Error>.failure($0) } ?? install
        Task { @MainActor [weak manager] in
            manager?.handleCompletion(key: key, httpStatus: httpStatus, result: result)
        }
    }
}
