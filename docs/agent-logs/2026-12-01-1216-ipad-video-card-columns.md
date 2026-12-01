# iPad video card columns

## User Input

Original:

```text
还剩下一个issue：帮我添加一个检测到iPad时可以调整视频卡片在屏幕上显示的列数的设置，默认还是现在的大小，action编译病安装到我的iPhone
```

English translation:

```text
One issue remains: add a setting that lets me adjust the number of on-screen video card columns on iPad. Keep the current sizes by default. Build it with GitHub Actions and install it on my iPhone.
```

## Changes

- Added a persistent, iPad-only Settings → Interface → Video Card Columns picker with Keep Default Layout and 2–6 columns.
- The default keeps the existing search list and every existing grid's columns and spacing. A manual selection enables the main search grid and adjusts the existing category, artist, tag, and related-video grids. Grid sizing uses container width so a narrow window or sidebar can use fewer columns. Horizontal carousels and non-grid lists remain unchanged.
- Reused the search result navigation and pagination callbacks in both result layouts. iPhone ignores the preference even if a stored value is present.

## Verification and limits

- Check the localized catalog, grid entry points, and Git diff locally; compile the iOS app and produce an IPA via the main-branch GitHub Actions workflow.
- An iPhone installation is not an iPad visual test. Verify the picker, saved setting, and split-window resizing on an iPad when available.
