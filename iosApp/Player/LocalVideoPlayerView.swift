import SwiftUI
import KSPlayer

/// Full-screen player for a locally-downloaded file. Reuses the project's
/// custom KSPlayerView (gestures, fullscreen auto-rotate, quality menu,
/// resume seek, floating back button) by feeding it a synthetic
/// VideoDetailScreenSnapshot whose single playback source is the local
/// file:// URL. Purely playback — no favorite / comments / related.
struct LocalVideoPlayerView: View {
    let videoCode: String
    let quality: String
    let title: String
    let fileURL: URL

    @State private var isFullscreen = false
    @State private var videoNaturalSize: CGSize?
    @State private var orientationWorkItem: DispatchWorkItem?
    @State private var hasOrientationLock = false
    private let initialSnapshot: VideoDetailScreenSnapshot
    /// Mirrors the streaming detail page's preference so portrait videos
    /// can stay portrait in fullscreen.
    @AppStorage("force_portrait_fullscreen_for_vertical_videos")
    private var forcePortraitForVerticalVideos: Bool = true

    @Environment(\.dismiss) private var dismiss

    @MainActor
    init(videoCode: String, quality: String, title: String, fileURL: URL) {
        self.videoCode = videoCode
        self.quality = quality
        self.title = title
        self.fileURL = fileURL
        let savedMillis = DownloadManager.shared.playbackPosition(videoCode: videoCode, quality: quality)
        self.initialSnapshot = VideoDetailScreenSnapshot.local(
            videoCode: videoCode,
            title: title,
            fileURL: fileURL,
            coverUrl: nil,
            playbackPositionMillis: savedMillis
        )
    }

    var body: some View {
        KSPlayerView(
            snapshot: initialSnapshot,
            isFullscreen: $isFullscreen,
            onProgress: { seconds in
                DownloadManager.shared.updatePlaybackPosition(
                    videoCode: videoCode,
                    quality: quality,
                    positionMillis: Int64(max(0, seconds) * 1000)
                )
            },
            onPlaybackEnded: {
                // Finished playing → reset resume so next open starts fresh.
                DownloadManager.shared.updatePlaybackPosition(
                    videoCode: videoCode,
                    quality: quality,
                    positionMillis: 0,
                    force: true
                )
            },
            onBack: { dismiss() },
            onNaturalSize: { size in videoNaturalSize = size }
        )
        .background(Color.black.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .enableInteractivePopOnHiddenNavBar(disabled: isFullscreen)
        .hidesTabBarOnAppear()
        .logScreen("LocalPlayer v=\(videoCode)")
        .statusBarHidden(isFullscreen)
        .ignoresSafeArea(edges: isFullscreen ? .all : [])
        .onDisappear {
            orientationWorkItem?.cancel()
            orientationWorkItem = nil
            if isFullscreen || hasOrientationLock {
                hasOrientationLock = false
                AppOrientationController.shared.unlockAfterFullscreen()
            }
        }
        .onValueChange(of: isFullscreen) { newValue in
            orientationWorkItem?.cancel()
            if newValue {
                hasOrientationLock = true
            }
            let workItem = DispatchWorkItem {
                orientationWorkItem = nil
                if newValue {
                    hasOrientationLock = true
                    AppOrientationController.shared.lockForFullscreen(to: fullscreenOrientation)
                } else {
                    hasOrientationLock = false
                    AppOrientationController.shared.unlockAfterFullscreen()
                }
            }
            orientationWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: workItem)
        }
        .onValueChange(of: videoNaturalSize) { _ in
            if isFullscreen {
                hasOrientationLock = true
                AppOrientationController.shared.lockForFullscreen(to: fullscreenOrientation)
            }
        }
    }

    private var fullscreenOrientation: VideoFullscreenOrientation {
        let isPortraitVideo: Bool = {
            guard let size = videoNaturalSize else { return false }
            return size.height > size.width
        }()
        if isPortraitVideo && forcePortraitForVerticalVideos {
            return .portrait
        }
        return .landscape
    }
}
