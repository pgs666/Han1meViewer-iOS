# 2026-12-11 Home Scroll Performance Optimization (iPad & iPhone)

## Summary
Eliminated main-thread scrolling stutter on `HomeView` (especially pronounced on iPad with more simultaneous visible cards and custom column widths) while preserving the marquee author-label effect.

## Changes
- **`iosApp/Core/UI/MarqueeText.swift`**: Replaced per-card `GeometryReader` + 30fps `TimelineView` with `.onGeometryChange` + GPU-driven Core Animation `.linear(...).repeatForever(autoreverses: false)` `.offset(x:)` (zero per-frame SwiftUI diffs on the main thread; automatically stops on disappear). Added VoiceOver consolidation (`.accessibilityElement(children: .ignore).accessibilityLabel(text)`) and `ceil(uiFont.lineHeight)` vertical framing.
- **`iosApp/Features/Home/HomeView.swift`**:
  - Isolated scroll-driven inline title visibility into `HomeScrollTitleState` (`@MainActor ObservableObject`) observed only by `HomeLargeTitleView` and `HomeInlineTitleBar`, using `.onScrollGeometryChange(for: Bool.self)` on iOS 18+ (with iOS 16–17 preference fallback) so scrolling never invalidates `HomeView.body`.
  - Hoisted `viewportWidth` measurement to `HomeView` root and passed precomputed `fixedCardWidth` to `HomeCategorySection` / `HomeVideoCardRail`, preventing per-rail secondary layout passes and duplicate resized image requests on iPad.
  - Switched Home card, banner, and "更多" links to value-based `NavigationLink(value: HomeRoute)` + `.navigationDestination(for: HomeRoute.self)` and added `Equatable` / `.equatable()` to `HomeBannerView`, `HomeCategorySection`, and `HomeVideoCard`.
  - Rendered `HomeVideoCard` bottom cover scrim only when `views` or `duration` is non-empty, using a high-contrast dark gradient with white text for Light/Dark legibility.
- **`iosApp/Features/Home/HomeViewModel.swift`**: Added `Equatable` conformance to `HomeScreenSnapshot`, `HomeBannerRow`, `HomeSectionRow`, and `HomeVideoRow`, and added Nuke `ImagePrefetcher` warming for banner + initial section covers on load.
- **`iosApp/App/Han1meViewerApp.swift`**: Configured `ImagePipeline.shared` on launch with `com.github.kean.Nuke.Cache` data cache (200 MB), tuned `ImageCache.shared` memory cache (100 MB / 250 items), background decompression, and task coalescing.
- **`iosApp/Core/UI/VideoCardStyle.swift` & `iosApp/Core/UI/CachedRemoteImage.swift`**: Removed redundant placeholder fill and inner `.clipped()` in `VideoCardCover`; switched `CachedRemoteImage` to semantic `Color(.tertiarySystemFill)`, structured `RetryTaskID`, and error icon shown only after retries are exhausted.

## Verification
- Built Release `iphoneos` (`xcodebuild`) on local macOS VM (`** BUILD SUCCEEDED **`) + `scripts/check_ipad_bundle.py` passed.
- Signed and installed onto USB-connected `iPhone 15 Pro` via `plumesign` (`Installation complete!`).
