# iOS 0.10.1 复盘：账号页与「我的」精简、后台自动重连

## 用户反馈
1. 注册页不需要展示服务器链接。
2. 「我的」右上角应显示当前登录账号；去掉「账号与同步」按钮，仅保留「同步」；移除无用文案，精简页面。
3. 服务器连接不上时后台自动连接，不要求用户手动重连。

## 已完成
- **AccountView**：删除服务器 URL 输入/设置入口/服务器地址展示；保留登录、注册、退出登录与「检查云端进度」；账号服务地址由客户端默认值内部使用。
- **ProfileView**：右上角账号胶囊显示账号名或「登录」，点击进入 `AccountView`；移除「账号与同步」行、顶部连接状态条、联动说明卡、底部长提示与长能力说明；保留「同步」行、3 个统计卡、资料与连接入口、简明外观与无障碍设置、版本与能力边界入口。
- **自动重连**：`LibraryStore` 新增 `retryTask` 与 `scheduleRetry()`，初始化时若已配置自动 `refresh()`，失败后每 12 秒后台重试；`saveConnection()` 也会取消旧重试并立即自动连接。
- **连接状态**：`ConnectionStatus` 移除手动「重试」按钮，仅显示自动连接状态与 spinner；`CoursesView` 云资源错误提示改为「云库自动重连中」，不再提供重试按钮。
- **版本**：`project.yml` app + extension 0.10.1 build 15；Profile 版本文案 0.10.1。

## 验证
- `xcodegen generate --spec ios/project.yml` exit 0
- 模拟器构建 `** BUILD SUCCEEDED **`
- `swiftc` 模型检查 PASS（含 AccountModels 断言）
- 真机构建 0.10.1 build 15 `** BUILD SUCCEEDED **`；`Info.plist` 0.10.1 / 15；`ShadowingLiveActivity.appex` 已嵌入
- `xcrun devicectl device install app` 成功安装到 Luna_iphone（`com.kael.shadowingtalk.ios`）

## 未验证 / 后续
- 未执行真机交互自动化测试；需手动验证右上角账号入口、登录状态展示和断网后的后台自动重连。
- 账号接口仍依赖网络；iOS 本机学习进度与跨端快照的字段映射/合并仍未启用。
