# iPad：全屏显示与可调窗口

现象是整套界面在横屏全屏状态下两侧有黑边，而不是视频保持比例产生的黑边。不能仅凭多任务切换器中的缩略图判定是窗口模式或确定根因。

- 按 [Apple TN3192](https://developer.apple.com/documentation/technotes/tn3192-migrating-your-app-from-the-deprecated-uirequiresfullscreen-key)，通过场景生命周期、启动画面和所有 iPad 方向支持动态缩放；不设置 `UIRequiresFullScreen`。该键是请求兼容模式，并非强制内容铺满显示器。单窗口场景也可调整大小，没必要启用多实例。
- 原版 IPA 已包含 iPad 设备族和合法的 `UILaunchScreen`。本版显式打包自适应启动 storyboard，根视图使用窗口提供的尺寸：背景铺满场景，控件尊重安全区。不按某款 iPad 的固定分辨率补宽，不强制 iPad 播放器改变整个窗口方向。
- 自签工具也可能修改最终的 `Info.plist`。不要启用类似 **iPad Fullscreen** 的签名选项。可解压最终 IPA，对其中的 `Payload/Han1meViewer.app` 运行 `python3 scripts/check_ipad_bundle.py <app目录>`。它验证的是打包配置，不是实机像素结果。

**真机验收：** 在反馈设备上直接打开「我的」而非应用切换器，横屏全屏检查两侧；再缩窄窗口、拉宽、回到全屏，确认控件随窗口重新排布而不是整张界面按比例缩放。若仍有黑边，记录 iPad 尺寸、iPadOS 版本、App 构建号、签名工具和全屏前台截图；对比同版未签名与已签名包的检查结果。
