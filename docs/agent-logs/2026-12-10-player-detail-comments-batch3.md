# Batch 3: Fix player audio/orientation/safe-area/seek glitches, detail preservation, and comment sheets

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

### Player Lifecycle, Gestures, Safe Area & Performance
- **`KSPlayerPlaybackStateCoordinator.swift` & `KSPlayerView.swift`**:
  - Added `isViewVisible` and `hasMountedOnce` tracking (`markAppear`/`markDisappear`) so off-screen players pushed behind another `VideoDetailView` never auto-play on `.bufferFinished` or resume-seek, and popping back to a manually paused video never unexpectedly auto-plays.
  - Cleaned up `longPressTask`, `endBoost()`, `dragState`, `hasMovedToSwipe`, `isPinching`, and `statusObserver.observe(nil)` on disappear; suppressed spurious controls toggle right after a brief long-press boost.
  - Stopped `networkSpeedSampler` polling when playback is not waiting/loading, cached `KSOptions` via `KSPlayerOptionsCache` (avoiding per-render allocations and global `KSOptions.isAutoPlay` mutation), and raised `AVPlayerStatusObserver.bufferedFraction` publish threshold to 1%.
  - Fixed retry when `coordinator.playerLayer == nil` via `reloadNonce`.
- **`KSPlayerLifecycleModifier.swift`, `KSPlayerControlsOverlay.swift`, `KSPlayerChrome.swift`, `KSPlayerSupport.swift`**:
  - Added `.dropFirst()` on `volumeObserver.$changeTick` and a 0.6s post-volume-swipe cooldown so the volume HUD no longer flashes on every video open or right after releasing a volume swipe.
  - Applied live key-window safe area insets (`KSPlayerSafeArea.windowInsets`) to fullscreen controls, seek HUD, boost hint, and empty placeholder back button so they never overlap the Dynamic Island/notch or Home Indicator; tightened inline vertical gesture dead zones from 84pt to 32pt.
  - Added `seekGuardUntil` (0.8s) and separated `onTapSeek` from `Slider.onEditingChanged` to eliminate scrubber thumb/time snap-back and duplicate seeks.

### Video Detail & Local Player
- **`VideoDetailView.swift`, `LocalVideoPlayerView.swift`, `VideoDetailViewModel.swift`, `VideoDetailComponents.swift`**:
  - Replaced uncancellable `asyncAfter(0.30)` fullscreen orientation locks with cancellable `DispatchWorkItem` (cancelled on disappear and re-evaluated if `videoNaturalSize` arrives in fullscreen).
  - Enabled `.enableInteractivePopOnHiddenNavBar(disabled: isFullscreen)` on `LocalVideoPlayerView`.
  - Kept `belowPlayerPager` mounted while in fullscreen (zero height / opacity / hit-testing disabled) to preserve scroll position, expanded description, and comment state across fullscreen toggles.
  - Preserved `.loaded` player state when pull-to-refresh fails (surfacing an action HUD error instead of tearing down active playback); debounced rapid `HorizontalVideoSection` taps with `.id(pushedSeriesVideoCode)`; scoped HUD spring animation to the HUD overlay; increased bottom scroll padding to clear the Home Indicator; deferred chained `.confirmationDialog` transitions in `ActionButtonRow`.

### Comments
- **`CommentComposerView.swift`, `CommentView.swift`, `CommentRepliesView.swift`, `CommentRowView.swift`, `CommentViewModel.swift`**:
  - Moved composer draft text `@State` inside `CommentComposerView` so typing no longer re-renders the entire comment list on every keystroke; added `.allowsHitTesting(false)` to the placeholder, loading/disabled submit state, cancellation cleanup, and sheet-local `.alert` for errors.
  - Added `.alert` and `@ObservedObject commentViewModel` to `CommentRepliesView`, hid the dead "查看 N 条回复" button inside the replies sheet, cached `reportReasons` once in `CommentViewModel.init`, and replaced hardcoded `hanime1.me` in comment reporting with `AppDomain.videoPageURL(code:)`.

## Verification
- Verified clean Swift compilation and regression suites via GitHub Actions `ios-app-build.yml` (`review_tests=true`).
