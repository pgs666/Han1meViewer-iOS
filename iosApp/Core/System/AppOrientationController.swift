import UIKit

enum VideoFullscreenOrientation {
    case portrait
    case landscape

    var mask: UIInterfaceOrientationMask {
        switch self {
        case .portrait:
            return .portrait
        case .landscape:
            return .landscape
        }
    }
}

final class AppOrientationController {
    static let shared = AppOrientationController()

    private(set) var supportedOrientations: UIInterfaceOrientationMask = AppOrientationController.defaultMask
    private var supportedOrientationsBeforeFullscreen: UIInterfaceOrientationMask?

    private init() {}

    static var defaultMask: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait
    }

    func lockForFullscreen(to orientation: VideoFullscreenOrientation) {
        // On iPad, fullscreen is relative to the current (possibly resized)
        // scene. Never narrow its advertised orientations or rotate the window.
        guard UIDevice.current.userInterfaceIdiom != .pad else { return }
        if supportedOrientationsBeforeFullscreen == nil {
            supportedOrientationsBeforeFullscreen = supportedOrientations
        }
        supportedOrientations = orientation.mask
        request(mask: orientation.mask)
    }

    func unlockAfterFullscreen() {
        guard UIDevice.current.userInterfaceIdiom != .pad else { return }
        let previousMask = supportedOrientationsBeforeFullscreen ?? Self.defaultMask
        supportedOrientationsBeforeFullscreen = nil
        supportedOrientations = previousMask
        request(mask: previousMask)
    }

    func enforceCurrentOrientationMask() {
        request(mask: supportedOrientations)
    }

    private func request(mask: UIInterfaceOrientationMask) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async {
                self.request(mask: mask)
            }
            return
        }

        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else { return }
        windowScene.windows
            .first { $0.isKeyWindow }?
            .rootViewController?
            .setNeedsUpdateOfSupportedInterfaceOrientations()
        windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }
}
