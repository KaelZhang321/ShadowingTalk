# 0.10.0 复盘：账号体系与 iOS 跨端同步预留

## 背景
用户要求增加账号体系，服务端接口与快照 schema 已按跨端设计写入 `docs/ACCOUNT_SYNC_API.md`；iOS 需预留账号登录与后续 `GET/POST /api/sync/progress` 拉取/上传同一份进度的能力。

## 已落地
- 服务端：从同工作区参考实现复制 `docs/ACCOUNT_SYNC_API.md`、`server/account_store.py`、`server/account_routes.py`、`server/test_account_store.py` 到本仓库；`server/app.py` 接入 `/api/auth/*` 与 `/api/sync/*` 路由与 SQLite 账号/进度存储。
- 远端：nginx 新增 `/api/auth/`、`/api/sync/` → `127.0.0.1:8765` 的 HTTPS 代理（备份 `exhand.conf.bak.20270101143918`），原有 `/api/cloud/` 与站点不受影响。
- iOS：新增 `AccountModels.swift`（`JSONValue`、账号响应、`LearningProgressSnapshot` v1 兼容字段）、`AccountClient.swift`（注册/登录/登出/me、云端进度 GET/POST）、`AccountSession.swift`（Keychain 会话、账号状态、检查云端进度）、`AccountView.swift`（Nexus 风格账号页）；`ShadowingTalkApp` 注入会话，`ProfileView` 增加「账号与同步」入口并更新文案到 0.10.0。
- 版本：0.10.0（build 14）。

## 设计一致性
- 账号页沿用 Nexus 深/浅色动态 token、卡片、圆角与 PressScale 交互；未改变训练工作台、词卡、Live Activity 与设置结构。
- 诚实边界：账号登录/注册/登出与 me 已可用；`GET/POST /api/sync/progress` 客户端与模型已封装并可检查云端快照元数据，但 **iOS 本地进度（LocalProgress/SavedExpression）与 Mac 快照字段的映射合并尚未启用**，不伪造同步状态。

## 验证证据
- `PYTHONPATH=server python3 -m unittest server.test_account_store server.test_cloud_library tools.test_cloud_upload tools.test_cloud_integration` → 23 tests OK。
- `curl https://152.136.109.23/api/auth/me`、`/api/sync/progress` → 401 未授权 JSON；`/api/cloud/v1/health`（带 token）→ version 1 ok。
- `swiftc` 纯模型检查（含 `AccountModels.swift`）→ PASS；`xcodegen` → 0；Simulator 构建 → BUILD SUCCEEDED；真机签名构建 → BUILD SUCCEEDED；`devicectl install` → App installed，版本 0.10.0 (14)，`ShadowingLiveActivity.appex` 已嵌入。

## 未验证与后续
- 未进行真机 UI 登录/注册自动化交互测试。
- 后续需实现 iOS 快照字段映射（LocalProgress/SavedExpression → v1 schema）、登录后拉取/冲突合并/上传、账号删除与令牌吊销 UI，以及 Mac 端同一账号联调。
