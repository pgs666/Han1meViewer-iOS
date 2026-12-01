# iPad homepage card sizing and live preview

## User Input

Original:

```text
我希望的是首页的卡片也跟随设置中的大小调整，最好能增加一个界面专门用于调整视频卡片大小，包含预览
```

English translation:

```text
I want the cards on the home page to resize along with the setting. Ideally, add a dedicated screen for adjusting video card sizes, with a preview.
```

## Changes

- The existing iPad column preference now sizes cards in each homepage rail. It controls how many cards fit in the horizontal viewport; the rails still scroll and the hero banner is unchanged. The default 184-point media width plus existing card padding is unchanged, as is the iPhone layout.
- Added a dedicated iPad settings page with interactive mock previews using the same homepage rail and video grid as the actual screens. The preview needs no network and the existing preference is preserved across upgrades.
- Column fitting shares the grid minimum width and gap; rail sizing subtracts its side insets and each card's surface padding to fit the visible width. Larger home cards use bucketed image requests to avoid constant resizes during window dragging.

## Verification and limits

- Compared the sizing math at all 2–6 selections across 7,840 viewport/selection combinations, including split-window and full iPad widths. Check the exact native build in GitHub Actions. Visual verification of the iPad-only settings on a physical iPad remains pending; an iPhone install only verifies delivery and leaves the setting hidden.
