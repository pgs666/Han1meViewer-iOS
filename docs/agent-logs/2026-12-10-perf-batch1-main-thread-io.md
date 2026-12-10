# Batch 1: Eliminate main-thread SQLite/disk I/O stalls and high-frequency UI redraws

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

### Downloads & Local Playback
- **`DownloadSessionDelegate.swift` & `DownloadManager.swift`**:
  - Throttled progress dispatches from `URLSessionDownloadDelegate` to 250ms intervals (always delivering final chunk) and patched `DownloadManager.items` in place instead of running `reloadItems()` on every chunk.
  - Throttled SQLite `updateProgress` writes to every 2s during active downloads, captured installed file size on the background delegate queue, backfilled legacy 0-byte finished entries asynchronously, and moved delete/cover-existence file operations off `@MainActor`.
  - Reset `refetchCounts` on `resume`/`enqueue`, cancelled active transfers on duplicate `enqueue`, avoided unnecessary `URLSession` instantiation at cold launch when no tasks are queued, and added `notifyConcurrencySettingChanged()` (wired from `SettingsView`).
- **`DownloadFileStore.swift`, `DownloadModels.swift`, `DownloadCoverLoader.swift`, `DownloadsView.swift`**:
  - Cached `downloadsRoot()` directory creation once per process; resolved `DownloadUIItem.localFileURL` dynamically in the current sandbox (preventing app-update container UUID breakage); removed synchronous `resourceValues` and `UIImage(contentsOfFile:)` from `DownloadsView.body` in favor of `DownloadCoverCache` async loading and background cover decoding/writing.
- **`VideoDetailViewModel.swift` & `LocalVideoPlayerView.swift`**:
  - Throttled online and local playback progress persistence to 5s deltas (plus immediate flush for `0`/forced updates) on dedicated serial background queues; cached initial local playback snapshot in `LocalVideoPlayerView.init` instead of querying SQLite inside `body`.

### Home & Core UI Smoothness
- **`HomeView.swift` & `HomeViewModel.swift`**:
  - Clamped `scrollOffset` updates to `0...36` so scrolling past the 36pt title transition stops triggering 60–120Hz full-tree re-renders; lowered `HomeBannerView` `resizeWidth` from `900` to `440`; reset `.loading` to `.idle` when `refresh()` is cancelled.
- **`MarqueeText.swift`, `CachedRemoteImage.swift`, `VideoCardStyle.swift`**:
  - Cached `NSAttributedString` width measurements, respected `accessibilityReduceMotion`, and capped `TimelineView` to 30fps.
  - Fixed `CachedRemoteImage` auto-retry `.task(id:)` to include `state.error != nil` so failed loads actually retry.
  - Made `VideoCardSurfaceModifier.cardBackground` a `static let`.

### KMP Shared Layer Performance
- **SQLDelight indexes (`8.sqm` + `.sq` schemas)**: added secondary indexes on `watch_history(watched_at_epoch_millis)`, `search_history(searched_at_epoch_millis, keyword)`, `download(added_at_epoch_millis)`, and `session_cookie(expires_at_epoch_millis)`.
- **`SqlDelightSessionStore.kt`**: added mutex-guarded in-memory cookie cache, skipping per-request SQLite `DELETE`+`SELECT *` and no-op `saveCookies` writes.
- **`WatchHistoryStore.kt`, `SearchHistoryStore.kt`, `WatchHistoryFeature.kt`, `VideoFeature.kt`, `SearchFeature.kt`**: wrapped multi-statement records in SQLite transactions, added atomic `recordAndGetPlaybackPosition` off main thread, ran search history writes on `Dispatchers.Default`, and stopped `WatchHistoryFeature.clear()` from re-querying.
- **`SharedAppEnvironment.kt`, `WebLoginFeature.kt`, `HomeFeature.kt`, `MineViewModel.swift`**: included `avatarUrl` in `AuthSnapshot`, populated `cachedCurrentUserId` from Home/Login fetches, and avoided a redundant back-to-back homepage fetch in `MineViewModel`.
- **`SetCookieParser.kt` & `MutationGuards.kt`**: precompiled cookie regexes and moved CSRF HTML extraction to `Dispatchers.Default` with regex fast-path.

## Verification
- Local KMP JVM unit tests (`:shared:jvmTest`) passing including new `SqlDelightSessionStoreTest` cache assertions.
- Pushed to `fix/review-navigation-downloads` and verified via GitHub Actions `ios-app-build.yml` (`review_tests=true`).
