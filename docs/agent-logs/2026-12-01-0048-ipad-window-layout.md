# iPad Pro landscape window layout

## User Input

Original:

```text
ipadpro2025 顺便看看这台设备的适配是不是有问题，群里有人反馈在这台设备中没法正确的全屏，左右（横屏）会小一圈，检查完之后push编译（以后这种直接提交到主分支吧，刚才那个也直接合并好了）
不是这个全屏布局，是整个软件的布局，你搞错了
```

English translation:

```text
Also check iPad Pro 2025 compatibility. Someone reported that fullscreen does not work correctly on this device and that the landscape layout is slightly smaller on both sides. After checking, push and build it. In the future, commit these changes directly to the main branch; the previous one has also been merged.
This is not the player fullscreen layout; it is the layout of the entire app. You misunderstood it.
```

## Findings

- The supplied screenshot shows the entire app window centered with black horizontal side bands inside the app window. This is separate from `KSPlayerView` fullscreen and `VideoDetailView` sizing.
- The app root was not explicitly filling the scene's horizontal safe area. On iPadOS windowed landscape presentation this leaves the scene background visible at both sides.

## Change

- Make the `WindowGroup` root fill the available scene, paint the system background through the safe area, and ignore the container's horizontal safe-area inset. This is limited to the app root and does not change video aspect-ratio or player fullscreen behavior.

## Verification

- Checked the supplied 1280x881 screenshot and traced the root `WindowGroup`, both tab layouts, and the player-specific fullscreen paths.
- The change must be verified by the macOS GitHub Actions device build on the connected iPad Pro 2025; no local Xcode is available.
