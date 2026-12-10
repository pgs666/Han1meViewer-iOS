# 2026-12-11 Pre-Release Review Fixes (P1 + P2)

Addressed all P1 and P2 findings from the `v0.4.1..HEAD` pre-release code review:

## P1 Fixes
- **Fullscreen orientation unlock race** (`VideoDetailView.swift`, `LocalVideoPlayerView.swift`): Tracked `hasOrientationLock` so exiting fullscreen and popping back within 0.30s still immediately calls `unlockAfterFullscreen()` in `.onDisappear`.
- **Chained hidden-nav-bar pop delegate leak** (`InteractivePopEnabler.swift`): Replaced per-view delegate swapping with a weak-keyed per-`UINavigationController` `NavPopGestureCoordinator` stack that saves UIKit's original delegate once and restores it only when the last active enabler exits.
- **Mine login check spinner deadlock** (`MineViewModel.swift`): Cancelled `sessionTask` and reset `isCheckingLogin = false` / `errorMessage = nil` inside `markLoggedIn()`.
- **Comment composer alert/dismissal collision** (`CommentComposerView.swift`, `CommentViewModel.swift`, `CommentRepliesViewModel.swift`, `CommentView.swift`, `CommentRepliesView.swift`): Scoped validation/network errors to `CommentComposerView`'s local alert via `String?` return values and deferred success alerts to `.sheet(..., onDismiss:)`.
- **Cloudflare presenter wedge over `.sheet`** (`CloudflareChallengeView.swift`): Switched `CloudflareChallengePresenter` to present `CloudflareChallengeView` via `UIHostingController` on the topmost active `UIViewController` so challenges triggered inside `.sheet` contexts (e.g. `CommentRepliesView` or deep links) present reliably without wedging `CloudflareRetryCenter`.
- **Auto-play-off stuck loading HUD** (`KSPlayerPlaybackStateCoordinator.swift`, `KSPlayerView.swift`): Synced `statusObserver.setPlaybackRequested(shouldAutoPlayCurrentSource ?? autoPlayOnEnter)` on first mount only.
- **Download task callback & file cleanup races** (`DownloadSessionDelegate.swift`, `DownloadManager.swift`): Added `taskIdentifier` guards to `handleProgress`/`handleCompletion`, generation tokens to `pause(_:)`, synchronous `.resume`/`.cover` unlink, and atomic staged-trash rename before background `.mp4` removal.
- **Web login `cf_clearance` shadowing** (`WebLoginFeature.kt`, `WebLoginFeatureTest.kt`): Normalized fresh unexpired `cf_clearance` cookies to host-only `siteDomain` and cleared prior `cf_clearance` rows before saving during confirmed Web login.
- **Release workflow Xcode alignment** (`.github/workflows/release.yml`): Updated Xcode selection from `Xcode_26.2.app` to `Xcode_26.6.app` to match `ios-app-build.yml`.

## P2 Fixes
- **Pagination merge preserving in-flight deletions** (`PaginatedViewModel.swift`, `OnlineWatchHistoryViewModel.swift`, `UserVideoListViewModel.swift`): Used the live `.loadingMore` snapshot and tracked `deletedVideoCodes` when merging/error-handling page loads.
- **Off-screen AVPlayer KVO re-attachment** (`KSPlayerView.swift`): Returned early from `handlePlayerState` before `statusObserver.observe(avPlayer)` when `!playbackState.isViewVisible`.
- **Following CF pagination cancel** (`FollowingView.swift`): Skipped `cancelLoading()` on disappear while `CloudflareRetryCenter.hasPendingReads` is active.
- **Resilient log directory recreation** (`AppLogger.swift`): Recreated `Documents/Logs` on `queue` if removed from Files.app mid-session.
- **Reduce Motion marquee truncation** (`MarqueeText.swift`): Used standard `.truncationMode(.tail)` when not scrolling.
- **Finished-size backfill state guard** (`DownloadManager.swift`): Verified item is still `.finished` before writing backfilled file sizes.
- **Current user ID cache token snapshot** (`SharedAppEnvironment.kt`, `HomeFeature.kt`, `WebLoginFeature.kt`): Captured `currentUserIdCacheToken` before `getHomePage()` so concurrent logout cannot be overwritten by an in-flight response.
- **Artist search 10th-page pagination** (`SearchFeature.kt`): Preserved `hasNext` when matches are found on the 10th scanned page.
- **Session store batch last-wins semantics** (`SqlDelightSessionStore.kt`, `SqlDelightSessionStoreTest.kt`): Deduplicated incoming cookie batches by key before diffing against the in-memory cache.
