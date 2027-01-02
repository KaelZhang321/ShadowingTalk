# 0.11.0 复盘：iOS 本地神经语音模型移植

## 用户需求

「进行本地神经语音模型的移植。」

## 落地内容

- 裁剪引入 FluidAudio：将 Mac 的 `Vendor/FluidAudio` 复制到 `ios/Vendor/FluidAudio`，仅保留 `Sources/FluidAudio`、`LuxTtsG2pResources`、`FastClusterWrapper`、`MachTaskSelfWrapper`，移除仅含 macOS slice 的 60MB `NemoTextProcessing.xcframework` 及 binaryTarget 依赖；Swift 代码中的 `#if canImport(CNemoTextProcessing)` 自动走文本规范化回退。XcodeGen 新增本地包 `FluidAudio` 并链接到 app target。
- 新增 `NeuralSpeechSupport.swift`：
  - `SpeechPolicy.systemLanguage` 与 `SpeechRequestIdentity`（从 Mac ShadowCore 适配）。
  - `NeuralSpeechVoice`（Heart `af_heart` / Michael `am_michael`）与 `NeuralVoicePreferences`（`shadow.speech.neuralVoice`）。
  - `SpeechModelStorage`：Application Support/ParrotShadowing/Models/Kokoro-v1.0，模型完整性/缺失路径/体积/旧目录兼容。
  - `LocalSpeechModelManager`：下载/取消/移除/重新检查、下载进度、manifest、就绪/失败状态；下载使用 FluidAudio 的 `KokoroAneResourceDownloader`。
  - `LocalSpeechModelSection`：我的页模型管理界面（状态、警告、音色选择、进度、下载/取消/移除按钮）。
- 新增 `NaturalSpeechService.swift`：
  - `NaturalSpeechRenderer` actor：加载 `KokoroAneManager` 离线合成，缓存 24 条/32MB，文本上限 2000 字、速度裁剪 0.55–1.35，voice pack 不存在时回退 Heart。
  - `NaturalSpeechService`：单 owner/request token 管理，超时（未就绪 1.8s、就绪 4.5s）回退系统语音。
  - `SpeechPlayback`：优先 AVAudioPlayer 播放渲染 WAV，失败回退 AVSpeechSynthesizer（premium > enhanced > 默认语音）。
- 接入：`WordSpeaker` 改为 `NaturalSpeechService.shared` 包装，点词自动播放/音标/例句按钮全部走统一服务；「我的」新增「本地语音模型」分区；版本 0.11.0 build 24。
- **重要安全边界**：FluidAudio 的 `KokoroAneManager` 明确注释：iOS 26.4+ 与 iOS 27 的 Kokoro CoreML 存在 BNNS/MPSGraph 进程内不可捕获崩溃（真机当前 iOS 27.3 命中）。因此 `NeuralSpeechSafety.isCrashProne` 在这些系统版本上主动禁用 Kokoro 初始化/合成并回退系统 TTS；模型下载与管理仍保留，仅安全系统版本且模型完整时启用本地神经语音。这是稳定性优先的保守策略，避免 App 崩溃。

## 验证

- xcodegen generate exit 0；纯模型检查 PASS。
- 模拟器 generic build `** BUILD SUCCEEDED **`；真机签名构建 `** BUILD SUCCEEDED **`。
- Info.plist 0.11.0 / 24；PlugIns 包含 `ShadowingLiveActivity.appex`。
- devicectl 安装到 Luna_iphone 成功（bundleID `com.kael.shadowingtalk.ios`，installationURL `file:///private/var/containers/Bundle/Application/D2D15598-5947-4294-9C39-0DC8CD5EB12F/ShadowingTalk.app/`）。

## 未验证 / 后续

- 未做代理运行时的真机模型下载/进度/移除 UI 与语音播放交互回归；需人工确认「我的 → 本地语音模型」界面、下载流程与点词自动播放。
- 当前真机 iOS 27.3 按安全保护禁用 Kokoro 合成并回退系统语音；需在兼容 iOS 版本或 Apple 修复后验证本地神经音色。若必须立即启用，需要 Apple 提供安全 CoreML 路线并移除对应保护。
