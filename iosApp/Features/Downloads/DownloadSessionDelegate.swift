import Foundation

/// Runs on the URLSession delegate queue and forwards state mutations to the
/// main-actor-isolated download manager.
final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate {
    private weak var manager: DownloadManager?
    // URLSession delivers all callbacks on the same serial delegate queue.
    private var installResults: [Int: Result<Int64, Error>] = [:]
    private var lastProgressDispatch: [Int: CFAbsoluteTime] = [:]
    private static let progressDispatchInterval: CFAbsoluteTime = 0.25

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
        let now = CFAbsoluteTimeGetCurrent()
        let taskID = downloadTask.taskIdentifier
        let isCompleteChunk = totalBytesExpectedToWrite > 0 && totalBytesWritten >= totalBytesExpectedToWrite
        if !isCompleteChunk,
           let previous = lastProgressDispatch[taskID],
           now - previous < Self.progressDispatchInterval {
            return
        }
        lastProgressDispatch[taskID] = now
        Task { @MainActor [weak manager] in
            manager?.handleProgress(
                key: key,
                taskIdentifier: taskID,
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
            let size = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            return size
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        lastProgressDispatch.removeValue(forKey: task.taskIdentifier)
        guard let key = task.taskDescription else { return }
        let httpStatus = (task.response as? HTTPURLResponse)?.statusCode
        let install = installResults.removeValue(forKey: task.taskIdentifier) ?? .failure(URLError(.cannotCreateFile))
        let result = error.map { Result<Int64, Error>.failure($0) } ?? install
        let taskID = task.taskIdentifier
        Task { @MainActor [weak manager] in
            manager?.handleCompletion(
                key: key,
                taskIdentifier: taskID,
                httpStatus: httpStatus,
                result: result
            )
        }
    }
}
