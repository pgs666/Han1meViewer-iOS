# Use playlist-style titles in Mine

## User Input

Original

> 我实测：播放清单界面不会遇到标题消失，你改的新版设置界面直接没有大标题了，让我的里面大多数界面都学一下播放清单界面

English translation

> In my testing the playlist screen keeps its title. The new Settings screen has lost its large title. Make most screens under Mine behave like the playlist screen.

## Change and verification

The forced inline mode in the previous Settings change removed the expanded title. Settings, Custom Mirror, Home Section Order, Video Card Size and Downloads now use the playlist screen’s native navigation title and shared tab-bar visibility modifier. Checked the modifier pair across these routes and the existing history and playlist routes. The login web view keeps its compact header. On iPhone, compare slow return swipes and cancellations with Playlists, both before scrolling and with the title collapsed.
