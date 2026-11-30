# iOS backup media CDN

## User Input

Original:

```text
安卓版有一个切换视频cdn的功能，帮我加入我们的iOS版app,使用action编译并用plumesign安装进我的iPhone手机
你缺少的工具链可以直接用pkexec申请安装，不要乱塞东西
```

English translation:

```text
The Android version has a feature to switch the video CDN. Add it to our iOS app, build it with GitHub Actions, and use PlumeSign to install it on my iPhone.
If any tooling is missing, you can request installation with pkexec; don't install unnecessary things.
```

## Changes

- Added a persistent Settings → Network toggle, disabled by default, following the Android upstream host mapping.
- Applied the setting when parsing playback sources and matching images, including the script playback fallback. Only the exact media hostname changes; paths, query strings, page links, and form fields are not rewritten.
- New downloads and expired-URL refreshes use the parsed video URLs. Existing transfer and resume data are not modified.
- Added JVM regression coverage for toggling, host boundaries, signed URLs, search covers, and the script fallback.

## Verification and limits

- The local checkout's Gradle launcher had CRLF line endings. Used an LF copy through standard input without rewriting the tracked launcher. The initial process-substitution invocation resolved the wrapper JAR relative to `/dev/fd` and was replaced by the stdin invocation.
- Existing playback and loaded pages are not restarted automatically. Reopen the video or refresh the page after switching.
- Native build verification is done by the iOS App Build workflow on macOS; installation uses the existing PlumeSign account and USB connection.
