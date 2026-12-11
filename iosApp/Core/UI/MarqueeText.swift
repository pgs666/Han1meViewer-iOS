import SwiftUI
import UIKit

/// Single-line text that auto-scrolls horizontally when its content
/// overflows the available width, otherwise renders as a regular Text.
///
/// Uses a "cylinder" pattern when scrolling: two copies of the text laid
/// out side-by-side with a fixed gap, the whole pair sliding leftward
/// continuously so the second copy reaches the start position exactly as
/// the first scrolls out — looks like a seamless loop with no jump.
///
/// Natural text width is measured via `NSAttributedString.size()` against
/// the supplied UIFont (the only reliable way; SwiftUI's `Font` doesn't
/// expose enough metrics for this). Layout is done inside a
/// GeometryReader so the marquee/static decision is recomputed when the
/// container resizes (e.g. on rotation, or when an adaptive grid changes
/// column count).
struct MarqueeText: View {
    let text: String
    var uiFont: UIFont = .preferredFont(forTextStyle: .caption1)
    var color: Color = .secondary
    /// Scrolling speed, in points per second.
    var speed: CGFloat = 28
    /// Gap inserted between the two copies (also between the tail of
    /// one loop and the head of the next).
    var gap: CGFloat = 32

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var containerWidth: CGFloat = 0
    @State private var isAnimating = false

    private static let widthCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 512
        return cache
    }()

    private struct AnimationKey: Equatable {
        let text: String
        let distance: CGFloat
        let needsScroll: Bool
    }

    var body: some View {
        let naturalWidth = Self.measuredWidth(text: text, font: uiFont)
        let needsScroll = !reduceMotion && containerWidth > 0 && naturalWidth > containerWidth
        let distance = naturalWidth + gap
        let duration = max(0.5, Double(distance / speed))

        ZStack(alignment: .leading) {
            if needsScroll {
                HStack(spacing: gap) {
                    singleLine
                    singleLine
                }
                .offset(x: isAnimating ? -distance : 0)
                .animation(
                    isAnimating
                        ? .linear(duration: duration).repeatForever(autoreverses: false)
                        : nil,
                    value: isAnimating
                )
            } else {
                Text(text)
                    .font(Font(uiFont))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Fix vertical extent to a single line of the given font.
        .frame(height: ceil(uiFont.lineHeight), alignment: .leading)
        .clipped()
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width.rounded(.down)
        } action: { newWidth in
            if newWidth != containerWidth {
                containerWidth = newWidth
            }
        }
        .task(id: AnimationKey(text: text, distance: distance, needsScroll: needsScroll)) {
            isAnimating = false
            guard needsScroll else { return }
            // Commit the x=0 frame before triggering the Core Animation repeatForever loop
            // so the animation runs purely on the render server with zero per-frame SwiftUI diffs.
            try? await Task.sleep(nanoseconds: 16_000_000)
            guard !Task.isCancelled else { return }
            isAnimating = true
        }
        .onDisappear {
            isAnimating = false
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private var singleLine: some View {
        Text(text)
            .font(Font(uiFont))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    private static func measuredWidth(text: String, font: UIFont) -> CGFloat {
        let key = "\(font.fontName)|\(font.pointSize)|\(text)" as NSString
        if let cached = widthCache.object(forKey: key) {
            return CGFloat(cached.doubleValue)
        }
        let width = ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width)
        widthCache.setObject(NSNumber(value: Double(width)), forKey: key)
        return width
    }
}
