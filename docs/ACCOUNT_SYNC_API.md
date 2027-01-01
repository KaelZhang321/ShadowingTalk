# 账号与学习进度云同步（Mac / 未来 iOS 共用）

服务端默认地址：`http://152.136.109.23:8765`（部署于 `server/app.py`，账号模块 `server/account_store.py` / `server/account_routes.py`）。

## 认证接口

| 方法 | 路径 | 说明 |
|---|---|---|
| POST | `/api/auth/register` | 注册并直接登录。Body：`{email, password, username?, platform?, device?}`；密码 6–128 位，邮箱唯一。返回 `{ok, token, expiresAt, user}` |
| POST | `/api/auth/login` | 登录。Body：`{email, password, platform?, device?}`；返回同上 |
| POST | `/api/auth/logout` | 携带 `Authorization: Bearer <token>`；注销当前会话 |
| GET | `/api/auth/me` | 校验并返回当前用户 `{ok, user}` |
| GET | `/api/sync/progress` | 获取当前账号最新进度快照（需登录） |
| POST | `/api/sync/progress` | 上传/更新学习进度快照（需登录） |

认证：`Authorization: Bearer <token>`。令牌仅注册/登录时返回一次，服务端只保存 SHA-256 摘要；密码使用 PBKDF2-HMAC-SHA256 加盐哈希（200k 次迭代）。

## 进度快照 schema（`LearningProgressSnapshot`）

Mac 端定义在 `mac/Sources/ShadowCore/AccountModels.swift`，iOS 端可直接复用相同 JSON 字段：

```json
{
  "schemaVersion": 1,
  "device": "mac",
  "platform": "macOS",
  "updatedAt": 1798784920.23,
  "progress": { "last": {}, "done": {}, "focus": {}, "scores": [], "loopCfg": {}, "targetLevel": "" },
  "courseLibrary": { "entries": {} },
  "growth": { "extraSentenceDays": {} },
  "ls100": { "sections": {} },
  "vocab": {},
  "phrases": { "order": [], "items": {} },
  "review": [],
  "srs": [],
  "attempts": [],
  "lessons": []
}
```

- `GET /api/sync/progress` 返回：`{ok, hasData, revision, updatedAt, device, platform, storedAt?, payload}`
- `POST /api/sync/progress` Body：`{payload, updatedAt?, device?, platform?, force?}`，返回 `{ok, accepted, revision, updatedAt, device, platform}`
- 冲突策略：默认按 `updatedAt` 最后写入胜出（LWW）；旧设备离线补传时间戳更旧会返回 `accepted:false` 并附服务器 revision/时间；`force:true` 可强制覆盖。
- 当前 Mac 端自动上传以下学习数据：学习进度/完成小节/专注时长/评分记录、课程收藏与在学章节、成长账本、100LS 档案、生词、短语库、旧复习队列、FSRS 卡片、录音评分历史、精讲库。
- 后续 iOS 建议流程：登录 → `GET /api/sync/progress` 拉取快照恢复本地状态 → 学习/复习后带同一 token `POST /api/sync/progress` 上传（`platform: "iOS"`、`device` 可用设备型号）。若需更细粒度的合并，可在同一 payload 的 `schemaVersion` 升级时扩展字段。
