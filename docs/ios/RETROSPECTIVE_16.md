# 0.10.3 复盘：片段听说循环自动跟读倒计时

## 用户反馈

「片段听说循环需要有一个自动跟读的一个倒计时，播放完成后，然后会显示一个跟读倒计时，倒计时完成后自动触发确认复诵，然后再进行播放，直到本句听说的10的都完成才停止。」

## 落地内容

- `PracticeViews.swift` 新增 `followCountdown` / `followCountdownTask` 状态；新增 `currentDrillCount`、`followCountdownTotal`（按当前句 `endMs - startMs` 向上取整并夹到 3–10 秒，缺失时 5 秒）、`cancelFollowCountdown()`、`startFollowCountdown()`。
- 100LS 第 4 步（`hundred && step == 3`，即片段听说循环）句子播放结束后，`acceptPlaybackCompletion()` 自动启动跟读倒计时；倒计时每秒递减，结束后自动调用 `confirmDrill()` 完成一次确认复诵。
- `confirmDrill()`：复诵次数 +1 并持久化；本句未满 10 次时自动 `play()` 重播下一遍；达到本句 10 次后取消倒计时并停止循环（成功触感）。
- `stopAndClear()` 统一调用 `cancelFollowCountdown()`；切句、上/下一步、退出、停止、录音、场景不活跃等路径都会取消倒计时。
- 舞台卡片 `focusStage` 内展示 `FollowCountdownBadge`（timer 图标、剩余秒数、进度条、「完成后自动确认并重播」），底部 dock 提示同步显示剩余秒数；step3 说明文案与训练规则副本同步更新。
- 手动「确认复诵」仍可用，并与自动流程共享同一计数/重播/停止逻辑；字幕开关、连读标注、速度、录音评分、97 遍单句循环计数等既有能力不变。
- 版本 0.10.3（build 17），project.yml app+extension 同步更新，Profile 版本显示更新。

## 验证

- `xcodegen generate --spec ios/project.yml` exit 0。
- `swiftc ... Models.swift DemoLibrary.swift CloudService.swift LinkageModel.swift LexiconModel.swift SOEModel.swift YoudaoDictionary.swift AccountModels.swift Checks/main.swift -o ios/.build/checks/model-checks && ios/.build/checks/model-checks` -> PASS。
- 模拟器 generic build -> `** BUILD SUCCEEDED **`。
- 真机签名构建（team AS9G43Y439）-> `** BUILD SUCCEEDED **`；Info.plist 0.10.3 / 17；PlugIns 包含 ShadowingLiveActivity.appex。
- `xcrun devicectl device install app --device 00008160-00141D2E04C14036 ...` -> 安装成功（bundleID com.kael.shadowingtalk.ios）。

## 未验证 / 后续

- 未在真机上自动执行完整的 10 遍倒计时与自动重播回归（需用户实际进入 100LS 第 4 步验证倒计时秒数、自动确认、第 10 遍停止、切句/退出取消）。
- iOS 本机学习进度快照映射与跨端同步仍为预留；账号服务依赖网络；无模拟器 runtime。
