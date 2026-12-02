import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

func run() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let source = dir.appendingPathComponent("transfer")
    let dest = dir.appendingPathComponent("saved.mp4")
    let old = Data("previous download".utf8)
    let new = Data("new download".utf8)
    try old.write(to: dest)
    try new.write(to: source)

    func response(_ status: Int, _ mime: String = "video/mp4") -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "https://cdn.example/video")!, statusCode: status,
                        httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime])!
    }
    func expectFailure(_ operation: () throws -> Void) {
        do { try operation() } catch { return }
        fatalError("Expected installation to fail")
    }
    func expectOldFile() throws {
        let saved = try Data(contentsOf: dest)
        precondition(saved == old, "Failed transfer replaced the saved file")
    }

    let rejected: [URLResponse?] = [nil, response(403), response(404), response(410), response(500),
                                    response(200, "text/html"), response(200, "application/json")]
    for candidate in rejected {
        expectFailure { try DownloadFileStore.installVideo(from: source, response: candidate, to: dest) }
        try expectOldFile()
    }
    try Data().write(to: source)
    expectFailure { try DownloadFileStore.installVideo(from: source, response: response(200), to: dest) }
    try expectOldFile()

    try fm.removeItem(at: source)
    expectFailure { try DownloadFileStore.installVideo(from: source, response: response(200), to: dest) }
    try expectOldFile()

    // Force the final rename to fail after a successful copy to the staging file.
    try new.write(to: source)
    let folder = dir.appendingPathComponent("folder")
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    expectFailure { try DownloadFileStore.installVideo(from: source, response: response(200), to: folder) }
    let files = try fm.contentsOfDirectory(atPath: dir.path)
    precondition(Set(files) == ["transfer", "saved.mp4", "folder"], "Staging file leaked")

    try DownloadFileStore.installVideo(from: source, response: response(200, "application/octet-stream"), to: dest)
    let replacement = try Data(contentsOf: dest)
    precondition(replacement == new)
    try fm.removeItem(at: dest)
    try DownloadFileStore.installVideo(from: source, response: response(206), to: dest)
    let firstDownload = try Data(contentsOf: dest)
    precondition(firstDownload == new)
}

try run()
print("Download install regression checks passed")
