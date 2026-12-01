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

/// Shared sizing for actual video grids and horizontally scrolling home cards.
enum VideoCardLayoutMetrics {
    static let spacing: CGFloat = 12
    // Manual column fitting uses the whole card, including its surface padding.
    static let minimumManualCardWidth: CGFloat = 144
    static let homeSideInset: CGFloat = 16
    static let defaultHomeCoverWidth: CGFloat = 184

    static func fittingColumns(requested: Int, availableWidth: CGFloat) -> Int {
        let columnStride: CGFloat = minimumManualCardWidth + spacing
        let widthWithTrailingSpacing: CGFloat = availableWidth + spacing
        var count = requested
        while count > 1 {
            let requiredWidth: CGFloat = CGFloat(count) * columnStride
            if requiredWidth <= widthWithTrailingSpacing { break }
            count -= 1
        }
        return count
    }

    static func homeCoverWidth(requested: Int?, viewportWidth: CGFloat) -> CGFloat {
        let availableWidth: CGFloat = viewportWidth - 2 * homeSideInset
        guard let requested, availableWidth.isFinite, availableWidth > 0 else {
            return defaultHomeCoverWidth
        }
        let count = fittingColumns(requested: requested, availableWidth: availableWidth)
        let gaps: CGFloat = CGFloat(count - 1) * spacing
        let cardWidth: CGFloat = (availableWidth - gaps) / CGFloat(count)
        return max(1, cardWidth - 2 * VideoCardSurfaceMetrics.padding)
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
        LazyVGrid(columns: columns, alignment: alignment, spacing: VideoCardLayoutMetrics.spacing, content: content)
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.width.rounded(.down)
            } action: { width in
                availableWidth = width
            }
    }

    private var columns: [GridItem] {
        guard let requested = VideoCardGridPreference.requestedCount(preferredColumns),
              availableWidth > 0 else { return defaultColumns }

        let fittingCount = VideoCardLayoutMetrics.fittingColumns(requested: requested, availableWidth: availableWidth)
        let column = GridItem(.flexible(minimum: 0), spacing: VideoCardLayoutMetrics.spacing)
        return Array(repeating: column, count: fittingCount)
    }
}
