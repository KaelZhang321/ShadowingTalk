# 0.10.9 复盘：点词自动发音与例句/音标播放

## 用户反馈

「点词这个页面，需要点击后自动进行播放，然后是否可以把 Mac 上的语音播放功能，也添加到 iOS 上，然后音标后边要有语音播放按钮，例句也需要语音播放按钮」

## 落地内容

- 点词自动播放：`openGlossary` 完成清理并设置 `sheet = .glossary` 后调用 `wordSpeaker.speak(cleaned)`；关闭词卡时 `onDisappear` 调用 `stop()`。
- `WordSpeaker` 扩展：`speak(_:language:)` 支持 en-US / en-GB，优先选择已安装 `.premium`、`.enhanced` 英语语音，再回退 `AVSpeechSynthesisVoice(language:)`；继续使用同一 `AVSpeechSynthesizer` 单例，播报前立即停止上一条。
- 音标按钮：有道美/英音标胶囊加扬声器图标并分别使用 en-US/en-GB；当美英音标均缺失而只有本地 IPA 时，IPA 旁新增独立扬声器按钮（44pt 触控）。
- 例句按钮：双语例句每句右侧增加圆形扬声器按钮，朗读 `item.en`；保留中文释义与来源展示。
- 与 Mac 功能边界：iOS 使用系统 `AVSpeechSynthesizer` 语音；Mac 的 Kokoro/FluidAudio 本地神经语音模型（ANE + 模型文件）未加入 iOS 包，避免引入大体积模型资产与额外依赖；如后续需要完全一致的音色，可再单独评估移植 FluidAudio/Kokoro 与模型下载策略。
- 版本 0.10.9（build 23），app 与 Live Activity 扩展同步 bump。

## 验证

- xcodegen generate exit 0。
- swiftc 纯模型检查 PASS。
- 模拟器 generic build `** BUILD SUCCEEDED **`。
- 真机签名构建 `** BUILD SUCCEEDED **`；Info.plist 0.10.9 / 23；PlugIns 包含 `ShadowingLiveActivity.appex`。
- devicectl 安装到 Luna_iphone 成功（bundleID `com.kael.shadowingtalk.ios`，installationURL `file:///private/var/containers/Bundle/Application/4F00AA35-B21E-4CDD-9AAD-394C36D287F4/ShadowingTalk.app/`）。

## 未验证 / 后续

- 未做代理运行时的真机试听回归（打开词卡是否立即发声、美音/英音音标按钮、本地 IPA 按钮、逐条例句播放、关闭词卡停止与打断）；需人工在真机确认。
- 当前使用系统 TTS 音色；未移植 Mac Kokoro 模型。
