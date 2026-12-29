# Clipboard video links for v0.5.1

## User Input

Original

> [https://github.com/pgs666/Han1meViewer-iOS/issues/16](https://github.com/pgs666/Han1meViewer-iOS/issues/16) 帮我把这个功能也加上吧，放在设置里面默认关闭，打开之后权限什么的别忘记申请了
>
> 暂时取消0.5.1的发布，等这个功能加完之后合进0.5.1
>
> 顺便用对应的commit关闭掉这个issue

English translation

> Add the feature requested in issue #16. Put it in Settings, leave it off by default and request the required permissions once enabled.
>
> Pause the 0.5.1 release and include this feature in 0.5.1 once it is ready.
>
> Close the issue through the corresponding commit.

## Changes

- Canceled [the initial release run](https://github.com/pgs666/Han1meViewer-iOS/actions/runs/52511671875) before tag creation. Added one line to the release notes for the new setting and included the issue closing keyword in the feature commit.
- Added an opt-in switch under Settings → App and localized it and the confirmation alert in Simplified Chinese, Traditional Chinese and English. Enabling the switch or returning to the foreground checks for a new URL or links in shared text. iOS handles paste authorization when reading the link values.
- Match supported sites and the active mirror path, keep the two catalogs separate and accept only positive numeric video IDs. Opening a suggestion uses the existing video detail sheet.
- Save only the pasteboard change count to suppress repeated prompts, including links copied from the app's own share sheet. A denied paste results in no suggestion.

## Verification

- Confirmed the original workflow ended as canceled and the remote tag was available for the new run.
- Type-checked the full Swift app with Xcode 26.5 targeting the iOS 16 simulator. The initial standalone compiler invocation lacked the Swift package module maps. Supplying the generated FFmpegKit and DisplayCriteria maps resolved the import error.
- Compiled the string catalog and checked the five new keys, languages and format placeholders. A macOS Swift check passed 30 URL cases, a shared message with multiple links and the existing search route.
- These checks used synthetic inputs. The system paste dialog and the new confirmation flow still need interactive device verification.
