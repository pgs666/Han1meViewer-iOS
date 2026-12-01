# Fix the new anime trailer category (#15)

## User Input

Original:

```text
https://github.com/pgs666/Han1meViewer-iOS/issues/15 帮我修好这个issue
```

English translation:

```text
Please fix this issue: https://github.com/pgs666/Han1meViewer-iOS/issues/15
```

## Changes

- Stop interpreting the homepage's Cosplay row as an anime trailer rail. Fetch the first page of `genre=新番預告` instead, using the existing search repository and the selected site's API base. Keep the existing section key and ordering preferences.
- Point the home section's More action and the advanced-search option to the same category, without adding a sort override. Omit the rail on the AV site or if the optional request is empty, fails, or exceeds five seconds. Parent cancellation still propagates.
- Preserve the visible release date from simplified search cards. Keep the simplified layout usable even when the page also has an empty normal-results container.

## Verification

- `:shared:jvmTest`: 85 tests passed, including Cosplay regression, filtered search request and pagination, trailer release date, optional request timeout, and AV-site exclusion.
- The first test run required two fixture corrections: use non-null recorded page parameters and run the mock HTTP integration on a real-time dispatcher so virtual time does not expire its deadline while Ksoup is dispatched to `Dispatchers.Default`.
- The previous `ed8e125` Actions run was cancelled before a macOS runner was assigned. Rerunning the same commit passed JVM tests, the Xcode device build, and the IPA upload. Issue #15 uses its own build on main.
- No iPad or live-site UI verification was performed.
