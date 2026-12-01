# Fix iPad grid compiler type-check timeout

## User Input

Original:

```text
还剩下一个issue：帮我添加一个检测到iPad时可以调整视频卡片在屏幕上显示的列数的设置，默认还是现在的大小，action编译病安装到我的iPhone
```

English translation:

```text
One issue remains: add a setting that lets me adjust the number of on-screen video card columns on iPad. Keep the current sizes by default. Build it with GitHub Actions and install it on my iPhone.
```

## Findings and change

- Actions run `46574520725` passed the shared JVM tests but Xcode timed out type-checking the overloaded arithmetic inside the range/filter expression in `VideoCardGrid.columns`.
- Replaced the expression with typed intermediate values and a short loop. The minimum card width, spacing, available choices, and default layout are unchanged.
- Compared the old and new width calculations across all settings, narrow windows, and boundary widths. The final Xcode/IPA check belongs to the build for this follow-up commit.
