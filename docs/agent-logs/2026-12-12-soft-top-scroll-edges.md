# Soft top scroll edges on iOS 26

## User Input

Original:

```text
帮我把顶部的标题栏都改成.soft
```

English translation:

```text
Set all top title bars to .soft.
```

## Changes

- Set the shared navigation stack's top scroll edge to `.soft` on iOS 26 so the style applies to the scrollable content in tabs, pushed screens, and sheets.
- Present the compact Home title in a top safe-area bar on iOS 26 so the Home scroll view extends its edge effect behind the title. Earlier iOS versions use the existing material overlay.
- Set the top scroll edge on the login and Cloudflare verification web views using UIKit.

## Verification

- The Debug build for the iPhone 17 Pro simulator passed with Xcode 26.5.
- `git diff --check` passed.
- Visual verification stopped at the user's request. The extra iPhone 17e simulator was shut down.
