# Resolve app-level Xcode build warnings

## User Input

Original:

```text
xcode 报了大量的 warn，能不能帮我一个个解决掉？
修复完之后帮我提交
```

English translation:

```text
Xcode reports many warnings. Can you help me resolve them one by one?
Commit the changes after fixing them.
```

## Changes

- Use scene geometry updates for fullscreen rotation on iOS 16 and later. Remove the obsolete rotation API and the unused orientation value.
- Remove the deprecated route button setting from the offscreen system volume view.
- Load the player fallback bitrate with AVFoundation's asynchronous API and cache it for the current item. Discard cancelled samples and samples for an item that changed during the load.
- Keep download metadata on the main actor during background file checks. Keep playback-position writes on their existing serial queues and isolate the Swift concurrency escape hatches to the SQLDelight-backed operations.

## Verification

- Clean Debug builds on Xcode 26.5 for the Intel iPad Pro 11-inch simulator passed before and after the fixes. The final build emitted zero warnings from app Swift sources.
- `bash tests/review/downloads/run.sh` and `git diff --check` passed.
- The first verification build caught a Swift parser error in the scene lookup. The corrected expression passed the clean build.

## Remaining diagnostics

- The pinned FFmpegKit release emits 53 Intel linker warnings. Its `libdav1d` assembly objects lack platform metadata and `libsmbclient` has alignment issues, including the linker's resulting fallback from chained fixups.
- Swift Package Manager also reports SDL2 pkg-config discovery for FFmpegKit's `ffplay` target. Making the locally installed MacPorts `sdl2.pc` discoverable replaced that diagnostic with a prohibited compiler flag, so the temporary symlink was removed.
- Xcode emits an AppIntents metadata warning for this app target. The app has no AppIntents dependency.
