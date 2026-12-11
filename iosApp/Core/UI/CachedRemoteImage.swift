import SwiftUI
import Nuke
import NukeUI

struct CachedRemoteImage: View {
    let urlString: String?
    let contentMode: ContentMode
    let resizeWidth: CGFloat?

    @State private var retryAttempt = 0

    private static let retryDelays: [UInt64] = [
        500_000_000,
        1_500_000_000,
        3_000_000_000,
    ]

    init(
        urlString: String?,
        contentMode: ContentMode = .fill,
        resizeWidth: CGFloat? = nil
    ) {
        self.urlString = urlString
        self.contentMode = contentMode
        self.resizeWidth = resizeWidth
    }

    var body: some View {
        LazyImage(request: imageRequest) { state in
            if let image = state.image {
                image
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Color(.tertiarySystemFill)
                    .overlay {
                        if state.error != nil && retryAttempt >= Self.retryDelays.count {
                            Image(systemName: "photo")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                    .task(id: RetryTaskID(attempt: retryAttempt, hasError: state.error != nil)) {
                        guard state.error != nil,
                              retryAttempt < Self.retryDelays.count else {
                            return
                        }

                        try? await Task.sleep(
                            nanoseconds: Self.retryDelays[retryAttempt]
                        )
                        guard !Task.isCancelled else { return }
                        retryAttempt += 1
                    }
            }
        }
        .id(retryAttempt)
        .onChange(of: urlString) { _ in
            if retryAttempt != 0 {
                retryAttempt = 0
            }
        }
    }

    private struct RetryTaskID: Equatable {
        let attempt: Int
        let hasError: Bool
    }

    private var imageRequest: ImageRequest? {
        guard let url = urlString.flatMap(URL.init(string:)) else {
            return nil
        }
        guard let resizeWidth else {
            return ImageRequest(url: url)
        }
        return ImageRequest(url: url, processors: [.resize(width: resizeWidth)])
    }
}
