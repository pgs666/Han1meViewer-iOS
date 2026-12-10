# Fix Cloudflare detection, cookie scoping, and challenge retry lifecycle

## User Input

Original:

```text
帮我review cf检测相关内容看看有没有逻辑问题
帮我全部改好并推送编译测试
```

English translation:

```text
Help me review the Cloudflare detection-related content to see if there are any logic issues.
Help me fix all of them, push, and run build/tests.
```

## Changes

### KMP Shared Layer
- **`Han1meHttpClient.kt` & `HanimeNetworkDefaults.kt`**:
  - Unified HTTP 403 and 503 Cloudflare validation with a single response-body read for 403, checking IP block first and then `cf-mitigated` header or Cloudflare challenge body markers (so 403 challenges without `cf-mitigated` are detected instead of falling through to `network:403`).
  - Scoped automatic anonymous fallback to `ANIME_BACKUP_HOSTNAMES` (`hanime1.me`, `hanime1.com`, `hanimeone.me`) so anime requests never fall back to the AV site `javchu.com`, and allowed anonymous GET fallback on HTTP 403 as well as 5xx.
- **`CloudflareFeature.kt`, `SessionStore.kt`, `SqlDelightSessionStore.kt`, `MemorySessionStore.kt`**:
  - Scoped challenge imports strictly to `cf_clearance` (newest unexpired entry matching the target host), preventing WebView session/CSRF cookies from overwriting active app login sessions.
  - Added `SessionStore.clearCookiesByName(domain, name)` and normalized imported `cf_clearance` domains to the target host so a stale host-only `cf_clearance` can no longer shadow a newly imported dot-prefixed `.domain` cookie in `CookieHeaderProvider`.
- **`WebLoginFeature.kt`**:
  - Stopped swallowing non-session-clearing errors (such as `DomainError.CloudflareBlocked`, `DomainError.IpBlocked`, or transient network failures) in `currentSessionSnapshot()`, allowing `MineViewModel` to trigger `CloudflareRetryCenter.retryOnCloudflare` and preserve cached account identity on transient errors.
- **Removed `CloudflareRetryHandler.kt`**:
  - Removed the unused Kotlin retry coordinator (Swift uses `CloudflareRetryCenter` exclusively).

### iOS Layer
- **`CloudflareRetryCenter.swift`**:
  - Added `hasPendingReads` (fixing the compilation break in `MineViewModel.cancelSessionRefresh()`) and removed references to the deleted Kotlin `CloudflareRetryHandler`.
- **`CloudflareChallengeView.swift`**:
  - Moved `CloudflareRetryCenter.signalResolved()` / `signalFailed(...)` into `.fullScreenCover(..., onDismiss:)` with `UUID` request IDs and an `isDismissing` guard so waiting tasks wake up only after modal dismissal completes.
  - Changed the dismiss button label from "完成" to "取消" to match its cancellation behavior.
  - Hardened `CloudflareWebView.Coordinator`: tracked `navigationGeneration`, cancelled pending cookie debounce on new navigations, required 2xx + non-mitigated + matching host in `decidePolicyFor navigationResponse`, ignored benign `NSURLErrorCancelled` / WebKit error 102 redirect interruptions, checked `window._cf_chl_opt`, selected newest unexpired `cf_clearance`, and serialized only `[clearanceCookie]`.
- **`DomainErrorCode.swift`, `ErrorMessage.swift`, `CloudflareVerifyButton.swift`, `MineView.swift`**:
  - Excluded `CloudflareChallengeFailure` from `DomainErrorCode.isCloudflare` to prevent re-trigger loops.
  - Tightened untokenized `ErrorMessage` fallback to stop mapping arbitrary `"forbidden"` strings to `error.cloudflare`.
  - Updated `CloudflareVerifyButton.indicatesCloudflare` to also match the cancelled verification message, and added `CloudflareVerifyButton` to `MineView`.
- **`CloudflareChallengeCenter.swift`, `AppDomain.swift`, `VideoDetailComponents.swift`, `VideoDetailViewModel.swift`, `CommentViewModel.swift`, `CommentRepliesViewModel.swift`**:
  - Added optional `url` parameter to `requestChallengeIfNeeded(for:url:)`, passed `AppDomain.videoPageURL(code:)` for video/comment reads and mutations, and wired missing Cloudflare challenge requests into comment/reply like actions.

## Mistake / Discovery During Verification
- Initial `DomainFallbackTest` for HTTP 403 challenge body without `cf-mitigated` failed because Ktor's `HttpRequestRetry` runs inside `HttpSend` before `HttpResponseValidator`, so `retryOnExceptionIf` never sees `DomainException` thrown by `validateResponse`. Fixed by including `response.status == HttpStatusCode.Forbidden` in anonymous `retryIf`, after which all 106 JVM tests passed.

## Verification
- Local KMP JVM tests: `java -Dorg.gradle.appname=gradlew -classpath gradle/wrapper/gradle-wrapper.jar org.gradle.wrapper.GradleWrapperMain :shared:jvmTest --offline` — 106 tests passed (including new `CloudflareFeatureTest`, expanded `WebLoginFeatureTest`, `DomainFallbackTest`, and `SqlDelightSessionStoreTest`).
- CI verification: pushed to `fix/review-navigation-downloads` and triggered `ios-app-build.yml` with `review_tests=true` to compile the iOS app and run the Swift regression suites (`tests/review/downloads/run.sh` and `tests/review/pagination/run.sh`).

## Known Limits / Follow-up
- Live Cloudflare Turnstile / WebKit challenge presentation timing still requires on-device acceptance testing.
