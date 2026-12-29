import SwiftUI
import UIKit

struct ClipboardVideoLinkPresenter: ViewModifier {
    static let enabledKey = "detect_clipboard_video_links"
    private static let lastChangeKey = "clipboard_video_last_change"

    @Binding var presentedVideo: DeepLinkedVideo?
    @AppStorage(ClipboardVideoLinkPresenter.enabledKey) private var enabled = false
    @AppStorage(ClipboardVideoLinkPresenter.lastChangeKey) private var lastChange = -1
    @Environment(\.scenePhase) private var scenePhase
    @State private var requestedChange: Int?
    @State private var suggestion: DeepLinkedVideo?

    private var canCheck: Bool {
        enabled && scenePhase == .active && presentedVideo == nil
    }

    static func didCopyVideoLink() {
        guard UserDefaults.standard.bool(forKey: enabledKey) else { return }
        UserDefaults.standard.set(UIPasteboard.general.changeCount, forKey: lastChangeKey)
    }

    func body(content: Content) -> some View {
        content
            .onAppear(perform: refresh)
            .onValueChange(of: canCheck) { _ in refresh() }
            // The system paste prompt can temporarily deactivate the scene.
            // Keep the same request alive until the clipboard changes.
            .task(id: requestedChange) { [requestedChange] in
                guard let requestedChange, canCheck, requestedChange != lastChange else { return }
                await checkLinks(change: requestedChange)
            }
            .alert(item: $suggestion) { video in
                Alert(
                    title: Text("检测到剪贴板视频链接"),
                    message: Text("打开视频 #\(video.videoCode)？"),
                    primaryButton: .default(Text("打开")) { presentedVideo = video },
                    secondaryButton: .cancel(Text("取消"))
                )
            }
    }

    private func refresh() {
        if !enabled || presentedVideo != nil {
            requestedChange = nil
            suggestion = nil
            if !enabled { lastChange = -1 }
            return
        }
        guard scenePhase == .active else {
            // Retry interrupted pattern detection, but keep an active paste request.
            if requestedChange != lastChange { requestedChange = nil }
            return
        }
        let change = UIPasteboard.general.changeCount
        guard requestedChange != change else { return }
        suggestion = nil
        requestedChange = change
    }

    @MainActor
    private func checkLinks(change: Int) async {
        let pasteboard = UIPasteboard.general
        let hasURLs = pasteboard.hasURLs
        if !hasURLs {
            // Check for embedded links before asking iOS for paste access.
            guard pasteboard.hasStrings,
                  let patterns = try? await pasteboard.detectedPatterns(for: [\.links]),
                  !patterns.isEmpty else { return }
        }
        guard !Task.isCancelled, enabled, presentedVideo == nil,
              UIApplication.shared.applicationState == .active,
              pasteboard.changeCount == change else { return }
        lastChange = change
        let urls: [URL]
        if hasURLs {
            urls = pasteboard.urls ?? []
        } else {
            guard let values = try? await pasteboard.detectedValues(for: [\.links]) else { return }
            urls = values.links.map(\.url)
        }
        guard !Task.isCancelled, enabled, presentedVideo == nil,
              pasteboard.changeCount == change,
              let code = urls.lazy.compactMap(DeepLinkParser.clipboardVideoCode).first else { return }
        suggestion = DeepLinkedVideo(videoCode: code)
    }
}
