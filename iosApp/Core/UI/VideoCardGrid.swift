import SwiftUI
import UIKit

enum VideoCardGridPreference {
    static let key = "ipad_video_grid_columns"
    static let automatic = 0
    static let choices = 2...6

    @MainActor static var isAvailable: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    @MainActor static func requestedCount(_ value: Int) -> Int? {
        isAvailable && choices.contains(value) ? value : nil
    }
}

/// Honors the iPad column preference without changing any screen's default
/// grid. Use the actual container width, not the device's screen bounds:
/// on iPad a navigation pane or a resized window can be much narrower.
struct VideoCardGrid<Content: View>: View {
    @AppStorage(VideoCardGridPreference.key) private var preferredColumns = VideoCardGridPreference.automatic
    @State private var availableWidth: CGFloat = 0

    private let defaultColumns: [GridItem]
    private let alignment: HorizontalAlignment
    private let content: () -> Content

    init(
        defaultColumns: [GridItem],
        alignment: HorizontalAlignment = .center,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.defaultColumns = defaultColumns
        self.alignment = alignment
        self.content = content
    }

    var body: some View {
        LazyVGrid(columns: columns, alignment: alignment, spacing: 12, content: content)
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.width.rounded(.down)
            } action: { width in
                availableWidth = width
            }
    }

    private var columns: [GridItem] {
        guard let requested = VideoCardGridPreference.requestedCount(preferredColumns),
              availableWidth > 0 else { return defaultColumns }

        let spacing: CGFloat = 12
        let minimumCardWidth: CGFloat = 112
        let fittingCount = (1...requested).reversed().first {
            CGFloat($0) * minimumCardWidth + CGFloat($0 - 1) * spacing <= availableWidth
        } ?? 1
        return Array(repeating: GridItem(.flexible(minimum: 0), spacing: spacing), count: fittingCount)
    }
}
