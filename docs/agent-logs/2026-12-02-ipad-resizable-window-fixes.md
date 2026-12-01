# Fix iPad resizable-window layout and recent regressions

## User Input

Original:

```text
帮我修复他们，主要是：ipadpro2025它不是在窗口化模式下黑边的，我也还需要保留可调整窗口的功能，你帮我搜索一下解决方案并整体修复这些问题
```

English translation:

```text
Please fix these issues. In particular, the iPad Pro 2025 black bars are not caused by windowed mode, and I still need resizable windows. Search for a solution and fix the problems overall.
```

## Changes and research

- Follow [Apple TN3192](https://developer.apple.com/documentation/technotes/tn3192-migrating-your-app-from-the-deprecated-uirequiresfullscreen-key): `UIRequiresFullScreen` is a deprecated compatibility-mode opt-out from multitasking and dynamic resizing. Remove it, keep a resizable single scene, all iPad orientations, a universal device target and an adaptive launch storyboard. The previous IPA already had device families 1/2 and a supported `UILaunchScreen` dictionary; it was not an iPhone-only binary. Do not equate that dictionary or the switcher screenshot with proof of the cause. See `docs/known-issues/ipad-display-sizing.md` for on-device validation and re-signing caveats.
- The root background extends behind safe areas; controls do not. iPad fullscreen playback stays within the scene without changing its orientation restrictions. The iPhone orientation path is unchanged. Check the actual built app in both debug and release packaging.
- Correction to the review: Apple's [single-value onGeometryChange](https://developer.apple.com/documentation/swiftui/view/ongeometrychange(for:of:action:)) is available on iOS/iPadOS 16. The temporary PreferenceKey workaround is unnecessary and is not included. Manual columns now use a minimum whole-card width of 144 pt; the preview reports the effective count. Default layout is unaffected.
- Return the primary home feed before fetching optional trailers. Keep the optional fetch bounded, cancellable, generation-guarded and separate from login checks. Restrict CDN rewriting to parsed media attributes and the standalone playback fallback, not arbitrary strings in comment or reply HTML.

## Verification

- Run the shared JVM suite (including isolation, cancellation, timeout, AV-site exclusion, and parser regressions), validate XML/plist/localizations, exercise width boundaries and the artifact checker, then use the main-branch native build. No iPad Pro 2025 is connected; CI passing is not visual confirmation of fullscreen or resizing.
