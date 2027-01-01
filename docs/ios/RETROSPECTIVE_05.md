# RETROSPECTIVE 05 · 原生 iOS 0.5（字幕控制、97 遍单句循环、腾讯云 SOE）

版本：`0.5.0` build `6`（Team `AS9G43Y439`，bundle `com.kael.shadowingtalk.ios`）。真机 `Luna_iphone` 已安装。无 Simulator runtime，本轮验证为服务端真实调用 + 纯模型检查 + 设备构建/安装，不含 UI/音频自动化验收。

## 1. 本轮 8 项反馈 → 落地映射

| # | 用户反馈 | 落地 |
| --- | --- | --- |
| 1 | 点词页翻译不对，Mac 不是有道而是释义、例句、词根词缀 | 移除词卡「在线翻译 / 有道」相关措辞与脚注；脚注改为「释义、例句与词根词缀来自 Mac 本机词库；AI 深度解析请在 Mac 使用」。保留随 App 打包的 3687 词 Mac 本机词库卡：中文义项、词根词缀·关联单词、macOS 系统词典·义项与例句、原句上下文、连读提示、收藏与系统朗读。 |
| 2 | 上一句 / 下一句样式难看 | 删除宽条旧导航，改为更紧凑的圆角步进器（圆形 chevron 按钮 + 居中 `n / N`，44pt 点击区），放在英文与中文字幕块下方。 |
| 3 | 中文字幕也要能切换上一句 / 下一句 | 中文字幕块下独立提供同一紧凑步进器，所有阶段可用；切句同时支持左右滑动。 |
| 4 | 片段循环默认中英字幕，可关闭中/英/全部 | 「英」「中」chips 改为独立开关；100LS 第 4 阶段默认中英；单句循环启动时默认中英（除非「跟读姿势」遮罩）；任意阶段可任意组合显示 / 关闭。 |
| 5 | 点词页关闭按钮调整 | 所有 sheet 右上角统一为圆形 X 按钮（32pt 视觉、44pt 点击区、无障碍标签「关闭」），替换文字「关闭」。 |
| 6 | 97 遍需要可以开启字幕 | 第 5 阶段默认隐藏但「英」「中」开关可用，允许切句与单句循环；不再固定隐藏。 |
| 7 | 可以按每一句做 97 遍跟读（单句循环） | 新增「单句循环」chip（长按播放同样触发），所有阶段可用；第 5 阶段每完成一次单句循环自动累计当前句 `drillLaps["blind:<sentenceID>"]` 与总 `blindRounds`（上限 97）并保存；显示总进度与当前句进度，达 97 可点「完成 97 遍」；完整盲跟确认流程保留。 |
| 8 | 添加腾讯 SOE 评分，97 步、英文、片段跟读在播放旁加录音按钮 | 100LS 第 2（英文）/3（片段）/4（97）阶段与七步第 6 阶段，播放键旁新增录音按钮（48pt 圆形；录音中红色停止，评测中 ProgressView）。录制 16kHz 单声道 16-bit WAV（最长 20 秒自动停止），经 `POST /api/cloud/v1/soe/evaluate` 服务端代理调用腾讯云 SOE-N；评分 sheet 展示总分/等级、准确度/流利度/完整度、逐词着色与低分词、改进建议、录音回放、再录一次。无配置/网络失败明确报错，不伪造分数。 |

## 2. 服务端与部署

- `server/cloud_library.py`：新增 `POST /api/cloud/v1/soe/evaluate`（Bearer 鉴权、JSON `{refText, audioBase64}`、12MB 上限、不持库锁），调用 `server/soe_client.py`；配置从数据目录 `soe_config.json`（或 `SHADOW_SOE_DIR`）读取，密钥仅在服务端，不下发手机；503 `soe_not_configured` / `soe_disabled`，400/502 分别映射参数音频与上游错误。
- `server/soe_client.py`：修复 WAV `fmt` 解析（`<HHIIHH`）并支持从 `SHADOW_PYDEPS` / 同目录 `pydeps` 加载 `websocket-client`。
- 远端：`/opt/shadow_cloud/` 更新 `cloud_library.py`、`soe_client.py`，`/opt/shadow_cloud/pydeps` 含 `websocket-client`；`/var/lib/shadow_cloud/soe_config.json` 0600；`shadow-cloud.service` 重启 active；nginx `/api/cloud/` 反代保持不变，原 exhand 站点未动。
- 本地局域网：LaunchAgent `com.kael.shadowcloud` 运行同一仓库脚本（0.0.0.0:8091）；`~/Library/Application Support/ShadowingTalkCloud/pydeps` 含 `websocket-client`，plist 增加 `SHADOW_PYDEPS`；数据目录 `soe_config.json` 0600；服务重启运行。
- 两端接口均用 3 秒 16k 单声道 WAV + `What are you becoming?` 实测返回 200（overall 56.9、grade 需加强、11 词、durationSec 3.0）；缺 Bearer 返回 401；`/health` 正常；已上传 10 门 Mac 课程保持不变。

## 3. 客户端实现要点

- `ios/Sources/SOEModel.swift`（复用 Mac ShadowCore 结果模型）、`SOERecorder.swift`（AVAudioApplication 权限、录音、回放、20s 自动停止、会话切回 `.playback`）、`CloudAPI.evaluateSOE`（POST、90s、解析服务端错误 envelope）。
- `PlayerModel` 新增 `loopCompletions`，单句循环重启时递增，练习页据此累计第 5 阶段单句进度。
- `PracticeViews.swift`：字幕 OptionSet 状态与阶段默认值、紧凑步进器、单句循环 chip、97 单句/总进度、录音与 SOE 评分 sheet、统一 X 关闭按钮、点词卡保留点击词形；录音/评测期间阻止切句、切阶段、播放与规则等冲突操作。
- `ios/project.yml`：版本 0.5.0 build 6，新增 `NSMicrophoneUsageDescription`。

## 4. 故意偏差与诚实边界

- 词卡未包含 Mac 的 AI 动态「词根拆解与记忆」段落（需要 Mac AI 生成/服务端代理），也未做在线翻译；当前展示的是本机词典与系统词典内容。用户所说「Mac 不显示有道」已对齐，不再出现有道/在线翻译界面文案。
- 单句循环在所有阶段均可用于听读/跟读，但只有 100LS 第 5 阶段计入 97 遍累计；第 1/2 阶段完整单元门槛不变（单句循环不冒充完整遍数）。
- 第 5 阶段单句循环每完成一遍即自动计 1 遍（依赖用户自觉跟读，无自动发音检测）；SOE 评分独立存在，不强制绑定计遍。
- SOE 只针对单句实时展示，不保存历史、不同步 Mac、不写入 FSRS；服务端配置缺失或额度不足时会明确报错。
- 配对/撤销、进度/FSRS/收藏同步、Handoff/APNs、AI 精讲、词卡 AI 段落仍待开发。

## 5. 验证证据

1. 服务端测试：`python3 -m unittest server.test_cloud_library tools.test_cloud_upload tools.test_cloud_integration` → 退出 0，20 项通过。
2. SOE 真实调用：本地 `http://127.0.0.1:8091/api/cloud/v1/soe/evaluate` 与远端 `https://152.136.109.23/api/cloud/v1/soe/evaluate` → HTTP 200。
3. 纯模型检查：`swiftc ios/Sources/Models.swift ios/Sources/DemoLibrary.swift ios/Sources/CloudService.swift ios/Sources/LinkageModel.swift ios/Sources/LexiconModel.swift ios/Sources/SOEModel.swift ios/Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks` → 退出 0，PASS（含 SOE 解码断言）。
4. `xcodegen generate --spec ios/project.yml` → 退出 0；Info.plist `0.5.0` build 6、含麦克风权限说明。
5. 设备构建：`xcodebuild -project ios/ShadowingTalk.xcodeproj -scheme ShadowingTalk -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath ios/.build-device -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=AS9G43Y439 build` → 退出 0，`** BUILD SUCCEEDED **`。
6. 真机安装：`xcrun devicectl device install app --device 00008160-00141D2E04C14036 ios/.build-device/Build/Products/Debug-iphoneos/ShadowingTalk.app` → `App installed`。

**未验证**：真机 UI 交互、麦克风权限弹窗、录音与 SOE 评分 sheet 实机操作、字幕开关与单句累计的真机行为、横向旋转/大字号/VoiceOver。详见 [NATIVE_VALIDATION.md](NATIVE_VALIDATION.md)。
