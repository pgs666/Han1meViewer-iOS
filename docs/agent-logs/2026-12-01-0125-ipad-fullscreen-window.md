# iPadOS full-screen window compatibility

## User Input

Original:

```text
ipadpro2025 顺便看看这台设备的适配是不是有问题，群里有人反馈在这台设备中没法正确的全屏，左右（横屏）会小一圈，检查完之后push编译（以后这种直接提交到主分支吧，刚才那个也直接合并好了）
不是这个全屏布局，是整个软件的布局，你搞错了
有图片：/home/pgs/Downloads/MaterialGram/photo_2026-12-01_00-45-36.jpg
不是因为没适配新款iPad吗？我的老款（2021款）倒是没问题，反正能修复就行
```

English translation:

```text
Also check iPad Pro 2025 compatibility. Someone reported that fullscreen does not work correctly on this device and that the landscape layout is slightly smaller on both sides. After checking, push and build it. In the future, commit these changes directly to the main branch; the previous one has also been merged.
This is not the player fullscreen layout; it is the layout of the entire app. You misunderstood it.
There is an image at the supplied path.
Isn't this because the new iPad is not supported? My 2021 model works fine. Fix it anyway.
```

## Findings

- The screenshot shows the complete application rendered as a centered 4:3 window with black horizontal side bands, not a player-level fullscreen layout.
- A new iPadOS windowing/compatibility presentation can keep an iOS app in a bounded window even when the SwiftUI root fills its own proposed size. The existing root safe-area fill helps the content inside that window but cannot force the scene itself to use the display.

## Change

- Keep the root safe-area fill and declare `UIRequiresFullScreen` in the iOS app Info.plist. This requests the traditional full-screen iPad presentation and avoids the new windowed compatibility layout that produced the reported side bands.

## Verification

- The supplied screenshot was inspected at 1280x881 and the black side bands were measured as part of the entire app presentation.
- GitHub Actions must verify the generated device IPA on macOS. Physical iPad verification is still pending because the currently connected USB device identifies as iPhone16,1, not an iPad Pro.
- PlumeSign reached Apple Developer services but its first signing attempt used a UUID where the tool expects the USBMux numeric device ID, so no installation occurred.
