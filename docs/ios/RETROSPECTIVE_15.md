# 0.10.2 复盘：我的页面视觉与设置重设计

## 用户反馈

「我的页面的所有的边距、字体、字号、设置等功能，需要调整，目前样式不好看。」

## 落地内容

- 页面间距 22pt；标题「我的」30pt Rounded Bold；右上角账号胶囊 36pt 头像 + 账号名/「登录」，最小高度 46pt，带轻描边与阴影，保持点击进入账号页。
- 统计区由三张独立小卡改为一张渐变卡，三列等宽：圆形图标 30pt、数值 24pt Rounded Bold + 单位 11pt、标题 11pt，列间细分隔线。
- 「同步」独立为高识别度卡片入口：38pt 图标圆、16pt Semibold 标题、12pt 状态副标题、右侧账号值 + chevron，整体按压缩放反馈。
- 区块标题统一为 13pt Semibold 弱化色 + 0.5 字距；内容卡统一 20pt 圆角、14pt 水平内边距、渐变表面、细描边与投影。
- 「资料与连接」行：36pt 图标块（绿色 10% 底）、16pt Medium 标题、12pt 弱化副标题、13pt Semibold 值、chevron，行高 ≥64，分隔线左侧缩进 52pt。
- 「外观与无障碍」：自绘三段胶囊选择（跟随系统 / 深色 / 浅色，选中 Brand.selection + green 文字/描边，点击触觉反馈与 0.2s 过渡，尊重 reduceMotion）；「大字号」「减少动效」改为图标块 + 标题 + 简短副标题 + 原生 Toggle 的图标设置行。
- 「关于」合并为单行入口：能力说明、当前版本 0.10.2 · Nexus 预览、本机模式 Badge 与 chevron；移除旧版长说明、底部 Notice 与未使用的 linkageCard。
- 版本 0.10.2 build 16；project.yml app 与扩展版本同步。

## 验证

- xcodegen generate exit 0。
- swiftc 纯模型检查（含 AccountModels 账号/快照 schema 断言）PASS。
- 模拟器 generic build `** BUILD SUCCEEDED **`（首次编译修复 ByteCountFormatter 静态方法调用后通过）。
- 真机签名构建 `** BUILD SUCCEEDED **`；Info.plist 0.10.2 / 16；PlugIns 保留 ShadowingLiveActivity.appex。
- devicectl 安装到 Luna_iphone（UDID 00008160-00141D2E04C14036）成功。

## 未验证 / 后续

- 未做真机运行时手工视觉与交互回归（无模拟器 runtime，代理未自动点击真机页面）；需用户在设备确认各字体尺寸、间距、浅色/深色下的观感。
- iOS 本机学习进度快照字段映射与跨端同步仍为预留；账号服务依赖网络。
