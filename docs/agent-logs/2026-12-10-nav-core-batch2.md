# Batch 2: Fix navigation stability, tab bar visibility, feature caching, and diagnostics I/O

## User Input

Original:

```text
帮我按批次修好这些内容并推送编译
```

English translation:

```text
Help me fix these items in batches, push, and compile them.
```

## Changes

### Navigation & App Core
- **`InteractivePopEnabler.swift`**:
  - Saved and restored `UINavigationController.interactivePopGestureRecognizer`'s previous `delegate` and `isEnabled` state in `viewDidDisappear` / `didMove(toParent: nil)` (only when still owned), preventing the root `UINavigationController` from being left with `delegate == nil` and freezing after popping back from `VideoDetailView`.
  - Avoided redundant `applyIfNeeded()` work on every `viewDidLayoutSubviews` pass and skipped `PagerEdgePopPriorityBridge.scheduleConfiguration()` on SwiftUI updates once paging recognizers are configured.
- **`PopToRootOnSignal.swift`**:
  - Extended `navigationControllerInChain` to BFS downward from the tab hosting controller when no ancestor `UINavigationController` exists, making tap-tab-to-pop-to-root work with `CompatibleNavigationStack` nested inside tab root views.
- **`TabBarHiddenModifier.swift` & `Han1meViewerApp.swift`**:
  - Added per-view `@State didAcquireHidden` guard in `HidesTabBarModifier` so cancelled interactive back-swipes never leak `hiddenRequesters` and permanently hide the tab bar.
  - Scoped `TabBarVisibilityController` per tab to avoid cross-tab re-renders on navigation transitions, and cleared `\.tabBarVisibility` on the deep-link `.sheet` so modal video presentations never hide the main tab bar.
  - Skipped unused `searchTabPopSignal` mutation on iOS 26+.
- **`SharedAppEnvironment.kt`**:
  - Cached stateless KMP feature instances via `by lazy` so repeated SwiftUI `body` / tab evaluations do not reallocate features or invalidate SwiftUI structural diffing.

### Diagnostics & Cache Safety
- **`AppLogger.swift`**:
  - Moved `ISO8601DateFormatter` formatting and regex redaction onto the serial `AppLogger.queue` (fixing concurrent thread-safety and main-thread regex work), cached `logsDirectory`, limited `pruneOldFiles()` to once per session or on rotation, and added serialized `clearAsync()` / `totalSizeBytesAsync()`.
- **`CacheStorage.swift`**:
  - Cleared `DataLoader.sharedUrlCache` alongside `ImagePipeline.shared.cache` and `URLCache.shared`, preserved live URLCache/WebKit/Nuke cache directories instead of deleting open files underneath them, and prefetched `.isRegularFileKey` in `directorySize`.
- **`CrashReporter.swift` & `SettingsView.swift`**:
  - Added `latestReportSummaryAsync()` / `clearReportsAsync()` and migrated Settings' crash report load, log size refresh, and log clear off the main thread (also fixing the stale log size race after tapping "清除日志").

## Verification
- Local KMP JVM unit tests (`:shared:jvmTest`) passing.
- Pushed to `fix/review-navigation-downloads` and verified via GitHub Actions `ios-app-build.yml` (`review_tests=true`).
