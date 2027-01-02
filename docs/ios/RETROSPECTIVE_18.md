# 0.10.5 复盘：片段听说遍数选择与重置当前阶段

## 用户反馈

「需要增加遍数选择， 默认是10遍，然后可以选择20、30、40遍，还可以重置当前学习阶段。」

## 落地内容

- 在 `TrainingPolicy` 增加 `drillTargetOptions = [10, 20, 30, 40]`，保留默认 `drillTarget = 10`。
- 练习页用 `@AppStorage("settings.drillTarget")` 保存选择（默认 10）；`effectiveDrillTarget` 校验取值并在以下所有位置替换固定 10 遍：阶段指标单位、dock 提示、阶段信息卡、倒计时横幅遍数文本 / ETA、自动跟读倒计时启动与停止条件、确认复诵上限、「全部句子 ≥ 目标」检查。
- 阶段信息卡增加 10/20/30/40 胶囊按钮（选中品牌青底深色字，44×38 触控区域，禁用录音中）；调低目标时自动将本句已有 `drillLaps` 计数收束到新上限，停止当前播放与倒计时并持久化。
- 自动跟读倒计时横幅右侧从 10 个小胶囊改为可扩展线性 ProgressView（宽 70），以适配 40 遍目标。
- 新增「重置当前阶段」入口：顶部菜单破坏性项与正文「重置本阶段」按钮，均弹出确认对话框。确认后停止播放/倒计时并清空当前阶段：七步清 `sevenLaps`；100LS 片段听说清本句听说计数（保留 `blind:*`）；100LS 97 步清 `blindRounds` 与 `blind:*`；统一将 `sentence` 归零并持久化，不影响其他阶段与已下载课程。
- 版本 0.10.5（build 19）；project.yml app 与扩展同步。

## 验证

- xcodegen generate exit 0；首轮模拟器构建曾因倒计时横幅多余 `}` 产生语法级联错误，已修复并重新构建通过。
- 模拟器 generic build `** BUILD SUCCEEDED **`。
- swiftc 纯模型检查（含 AccountModels 账号/快照 schema 断言）PASS。
- 真机签名构建 `** BUILD SUCCEEDED **`；Info.plist 0.10.5 / 19；PlugIns 保留 ShadowingLiveActivity.appex。
- devicectl 安装到 Luna_iphone（UDID 00008160-00141D2E04C14036）成功。

## 未验证 / 后续

- 未做真机运行时手工回归（遍数切换、40 遍倒计时、确认弹窗、重置当前阶段后状态）；
- iOS 本机学习进度快照字段映射与跨端同步仍为预留；账号服务依赖网络。
