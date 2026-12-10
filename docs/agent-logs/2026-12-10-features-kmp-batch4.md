# Batch 4: Fix search filters, list deletions, settings/account UX, and KMP parser/HTTP overhead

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

### Search & Following
- **`SearchFilterOptions.swift`, `SearchFilterSheet.swift`, `SearchViewModel.swift`, `SearchView.swift`, `ArtistVideosView.swift`**:
  - Keyed `SearchFilterOption` `Equatable`/`Hashable` by `searchKey` / `id` and resolved restored history filters against `SearchOptionCatalog` (resetting filters when empty), fixing missing selection highlights and duplicate tags after restoring search history.
  - Cached preferred locale lookup in `SearchFilterOption`, ensured `SearchFilterSheet.selectedTagSectionID` initializes when catalog loads asynchronously, moved `SearchViewModel` history load/clear SQLite work off `@MainActor`, and loaded `SearchOptionCatalog.shared` asynchronously in `ArtistVideosView`.
- **`FollowingView.swift`**:
  - Moved `.navigationDestination` out of the conditional `switch` branch onto the stable navigation stack content and replaced eager `HStack` with `LazyHStack` for collapsed subscribed artists.

### History, Playlists, Settings & Account
- **`WatchHistoryViewModel.swift`, `WatchHistoryView.swift`, `OnlineWatchHistoryViewModel.swift`, `UserVideoListViewModel.swift`**:
  - Serialized rapid/multi-row swipe deletions instead of cancelling in-flight requests, handled `CancellationError`, allowed deletions during `.loadingMore`, cancelled mutation tasks in `deinit`, and wrapped `WatchHistoryView`'s empty state in a `ScrollView` so `.refreshable` works.
- **`SettingsView.swift` & `VideoCardLayoutSettingsView.swift`**:
  - Separated custom-mirror warning and domain-switch confirmation alerts with a 150ms dismissal handoff so UIKit no longer drops the second alert.
  - Restored red destructive button styling on cache/history clear buttons, moved history clears off `@MainActor`, cancelled `CustomMirrorView` connection test tasks on disappear, and clamped home preview column count with `max(1, ...)`.
- **`MineView.swift` & `LoginView.swift`**:
  - Disabled logout tap while `isCheckingLogin` is active, moved `.onDisappear` session cancellation outside `CompatibleNavigationStack` so pushing sub-pages doesn't abort and re-fetch the homepage, and deferred `onLoginSuccess` past `LoginView`'s dismissal transition.

### KMP Shared Performance
- **`SearchFeature.kt`**: capped `searchArtist()` page scan loop at `MAX_ARTIST_SCAN_PAGES = 10`.
- **`KsoupHtmlParser.kt`**: eliminated redundant `select("img")` / `select("a")` / `span.report-btn` / `load-replies-btn` traversals in card and comment loops, and collected all `input[name]` attributes in a single pass per comment.
- **`Han1meHttpClient.kt`**: removed unused `ContentNegotiation` and `Logging` (`LogLevel.NONE`) plugins and replaced 2–6s `exponentialDelay()` on cross-mirror retries with `constantDelay(millis = 100L)`.

## Verification
- Local KMP JVM unit tests (`:shared:jvmTest`) passing.
- Pushed to `fix/review-navigation-downloads` and verified via GitHub Actions `ios-app-build.yml` (`review_tests=true`).
