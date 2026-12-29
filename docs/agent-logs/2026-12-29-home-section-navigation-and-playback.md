# Home section navigation and playback source parsing

## User Input

Original excerpts with connection details omitted

> 请你修复bug：点击首页栏目的更多，再点击里面的视频内容，会让app假死，不响应任何操作。
>
> 你找到问题了就直接修复就是了，不用来回测试这么多。另外现在没法正常播放视频，会显示未解析到可播放源，也修复

English translation

> Fix the app hanging and becoming unresponsive after opening More in a Home section and tapping a video.
>
> Once you find the issue, fix it directly and keep the testing brief. Videos also fail to play with the message “No playable source found.” Fix that too.

## Changes

- Home section cards in `ArtistVideosView` now use the same `HomeRoute.video` destination as Home cards. The previous switch from a value-based section link to a view-based detail link stalled SwiftUI on iPadOS 16. The artist, subscription and keyword grids still work in stacks that define their own destinations.
- The watch page now stores MP4 URLs in `source[data-src]` until the web player initializes. `KsoupHtmlParser` reads that attribute first, falls back to `src` and applies the backup CDN setting to both. Restricting extraction to source elements also excludes caption tracks.
- Added a parser regression test for deferred and legacy URLs, query escaping, relative paths, default selection, quality order, captions and the backup CDN.

## Verification

- A separate fixture app on an iPad Pro running iPadOS 16.6.1 reproduced a main-thread stall on the first Home section card before the detail load started. The fixed build completed 12 navigation actions with five columns and 16 with automatic columns, including repeated selection, pagination and returning during loading. Playback used a local sample. Simulator work stopped after the physical device reproduced the issue.
- All 26 JVM parser tests passed. The local wrapper had CRLF line endings, so the test run used the Gradle wrapper JAR directly. The compiled parser read three HTTPS MP4 sources from current watch-page HTML in 1080P, 720P and 480P order.
- Xcode 26.5 built the Debug device app with the production bundle ID and the iPad bundle check passed. The fixture app was removed. The installed update reports build `2026.12.29` and retains the original app data container. Online playback verification covered source extraction.
