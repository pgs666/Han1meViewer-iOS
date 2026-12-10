import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Owns every on-disk path and resume-data mutation used by downloads.
enum DownloadFileStore {
    private static let cachedDownloadsRoot: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    static func downloadsRoot() -> URL {
        cachedDownloadsRoot
    }

    static func videoURL(videoCode: String, quality: String) -> URL {
        downloadsRoot().appendingPathComponent("\(videoCode)_\(quality).mp4")
    }

    /// Called synchronously while URLSession still owns the temporary file.
    static func installVideo(from source: URL, response: URLResponse?, to destination: URL) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.cannotParseResponse)
        }
        // CDNs may serve a challenge or an error document with HTTP 200.
        // Some valid videos arrive as octet-stream or without a media type.
        let mime = http.mimeType?.lowercased() ?? ""
        guard !mime.hasPrefix("text/"), mime != "application/json", !mime.hasSuffix("+json"),
              mime != "application/xml", !mime.hasSuffix("+xml") else {
            throw URLError(.cannotDecodeContentData)
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: source.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { throw URLError(.zeroByteResource) }

        // Stage on the destination volume. POSIX rename atomically installs
        // the completed copy, including when a previous download exists.
        let staged = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staged) }
        try FileManager.default.copyItem(at: source, to: staged)
        guard rename(staged.path, destination.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    static func resumeDataURL(videoCode: String, quality: String) -> URL {
        downloadsRoot().appendingPathComponent("\(videoCode)_\(quality).resume")
    }

    static func coverURL(videoCode: String, quality: String) -> URL {
        downloadsRoot().appendingPathComponent("\(videoCode)_\(quality).cover")
    }

    static func consumeResumeData(videoCode: String, quality: String) -> Data? {
        let url = resumeDataURL(videoCode: videoCode, quality: quality)
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.removeItem(at: url)
        return data
    }

    static func saveResumeData(_ data: Data, videoCode: String, quality: String) {
        try? data.write(to: resumeDataURL(videoCode: videoCode, quality: quality), options: .atomic)
    }

    static func removeFiles(videoCode: String, quality: String) {
        let urls = [
            videoURL(videoCode: videoCode, quality: quality),
            resumeDataURL(videoCode: videoCode, quality: quality),
            coverURL(videoCode: videoCode, quality: quality),
        ]
        urls.forEach { try? FileManager.default.removeItem(at: $0) }
    }
}
