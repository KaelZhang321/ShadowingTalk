# 鹦鹉跟读 TV · 服务器 + 电视端双端产品优化方案

> 版本：v1.4.1 规划稿 · 2026-12-28
> 适用约束：**运行时只有云服务器与 Android TV 两端，不存在 Mac 作为生成机、中转机或调试机。**
> 目标：消除全部本地 Mac 依赖，让两端自洽运行、可运维、可扩容。

---

## 1. 约束与产品目标

### 1.1 硬约束
1. **运行时拓扑**：一台云服务器（`/opt/shadowing_tv`，`shadowing-tv.service`，TCP 8765 / UDP 8766）+ 一台或多台 Android TV（Sony BRAVIA 4K VH22，Android 12）。
2. **无 Mac**：不再有本地脚本生成映射、不再有本地 `adb shell am start --es base_url`、不再有本地 `tar over ssh` 发布、不再有本地缓存/语料目录。
3. **不碰现有业务**：同机 `exhand-offline.service` 与 80 端口站点必须保持可用。

### 1.2 产品目标
| 目标 | 验收口径 |
|---|---|
| 开机即用 | 电视首次开机无需任何外部设备，自动连上云端并显示 764 门课程目录 |
| 两端自洽 | 语料、音频映射、服务地址、版本信息全部由服务器下发或随包内置，服务器重启后自动恢复 |
| 音频可用 | 已映射课程 `/api/audio` 返回 206 / `audio/mp4`；无音频课程在 UI 明确标识，不产生"静音困惑" |
| 电视可配置 | 在电视上用遥控器即可切换/输入服务地址、恢复默认、自测连通性 |
| 服务器可运维 | 仅通过 SSH 即可完成部署、映射更新、健康检查、回滚与日志排查 |

---

## 2. 现状诊断：7 处 Mac 依赖与 1 项阻塞

| # | 环节 | 当前实现（依赖 Mac） | 去掉 Mac 后的后果 | 优先级 |
|---|---|---|---|---|
| 1 | 电视连接云端 | 设置页只读，跨公网必须 Mac 执行 `adb shell am start --es base_url http://152.136.109.23:8765`；失败页提示"在电脑运行 server/app.py" | **电视无法指向云端，产品直接不可用** | P0 |
| 2 | 云安全组 | **已放行**：2026-12-28 14:55 公网实测 TCP 8765 全通（`/api/health` 200、`/api/catalog` 200、`/api/audio` 206）；15:13 复测 22/80 亦恢复（SSH 公钥登录成功、`/` 与 `/admin/` 200） | 原阻塞已解除，22/80 异常已自行恢复 | 已完成 |
| 3 | 音频映射数据 | `tools/match_bili_audio.py` 在 Mac 生成 `data/bili_audio_map.json`，被 `.gitignore` 排除，靠人工上传；当前 33 条 | 服务器重装/换机/扩容即丢失映射；无法在服务器侧再生成 | P0 |
| 4 | 语料基础数据 | `data/youtube_corpus.json`（13.9 MB，764 门 / 19,993 句）由 Mac 跑 Node + yt-dlp + parroto 同步生成，同样被 `.gitignore` 排除 | 服务器不自包含，重建环境需 Mac + YouTube 出网 | P0 |
| 5 | 音频覆盖率 | 仅 33/764 门（4.3%）有 B 站音频；匹配器依赖 Mac 访问 B 站 `view` / `search` 接口（服务器侧被 WAF 412 拦截） | 绝大多数课程只能练字幕，与"影子跟读"定位不符 | P1 |
| 6 | 客户端构建与分发 | 在 Mac 执行 `tools/build_apk.sh`，安装靠 adb 或手动传包 | 改客户端后没有构建、分发与升级通道 | P1/P2 |
| 7 | 服务部署与运维 | 从 Mac `tar over ssh` 上传 + 手工 `systemctl restart` | 无 Mac 时缺少标准化、可回滚的服务器侧发布流程 | P2 |
| 8 | 文案与引导 | 设置页/失败页含"电脑 IP""在电脑运行 server/app.py""adb 启动"等字样 | 与实际部署形态矛盾，误导用户 | P0 |

> 说明：2026-12-28 14:55 云安全组放行 TCP 8765 后从公网直连实测：`/api/health` 200（0.05 s）、`/api/catalog` 200（764 门 / 19,993 句）、`/api/video/iG9CE55wbtY` 200（3 小节 18 句）、`/api/stream` 200（`source=bilibili`）、`/api/audio` Range 206（`audio/mp4`，1.0 s）、未映射课程 502 `audio_unavailable`（0.15 s）。`biliMapped=33`、`youtubeReachable=false`、`audioMode=bilibili-first`。
> 14:55–15:07 期间曾出现 22 与 80 端口「TCP 握手成功但无应用响应」，15:13 复测已恢复：SSH 公钥登录成功、`/` 与 `/admin/` 均 200、现有 `exhand-offline.service` 与 `shadowing-tv.service` 同时 active。该服务只监听 8765 / UDP 8766，不占 22/80。

---

## 3. 目标架构：服务器自治 + 电视瘦客户端

```
                    ┌───────────────────────────────────────────┐
                    │              云服务器（唯一数据源）           │
                    │  /opt/shadowing_tv  ·  shadowtv 账号        │
                    │                                           │
                    │  静态随包数据（入库、自包含）                 │
                    │   ├─ data/youtube_corpus.json  764 门语料   │
                    │   ├─ data/bili_audio_map.json  音频映射     │
                    │   └─ data/bili_catalog_seed.json 合集种子   │
                    │                                           │
                    │  server/app.py（TCP 8765 / UDP 8766）       │
                    │   ├─ /api/catalog /api/video   目录与字幕   │
                    │   ├─ /api/stream /api/audio    B 站直链代理 │
                    │   ├─ /api/health /api/version  健康与版本   │
                    │   └─ 后台任务：直链刷新 / 映射巡检 / 热重载  │
                    │                                           │
                    │  出站：api.bilibili.com/x/player/playurl    │
                    │        + B 站音频 CDN（已实测可达）          │
                    └────────────────┬──────────────────────────┘
                                     │  TCP 8765（云安全组放行）
                    ┌────────────────┴──────────────────────────┐
                    │              Android TV（瘦客户端）         │
                    │  启动：手动地址 → 局域网 UDP → 内置云端默认   │
                    │  设置页：地址可编辑 / 恢复默认 / 连通自测     │
                    │  本地：Canvas UI · 7 步法 · 评分 · 生词本    │
                    │  不保存媒体与字幕文件，无 Key                │
                    └───────────────────────────────────────────┘
```

设计原则：
- **数据随包，不随人**：所有静态数据进 Git 与部署包，服务器不依赖任何开发机产物。
- **连接默认云端，局域网仅作可选加速**：默认地址内置在 APK 中；同网段时 UDP 8766 自动发现可覆盖为更快的内网地址。
- **服务端只做它能做的**：B 站 `playurl` 与 CDN 在服务器可达，用于音频直链；B 站 `search/view` 在服务器被 412 拦，因此候选发现改为随包静态种子 + 受控更新，不让服务端硬闯 WAF。
- **电视端无外部工具依赖**：不用 adb、不用电脑，功能闭环在遥控器上。

---

## 4. 分阶段实施计划

### P0 · 打通双端（必须，完成后即可脱离 Mac 使用）

#### P0-1 放行云安全组 TCP 8765
在云控制台为实例 `152.136.109.23` 添加入站规则：TCP 8765，来源按需限定电视出口 IP（更优）或 `0.0.0.0/0`。UDP 8766 仅在同局域网电视需要广播发现时放行，公网电视无需。
- 验收：`curl http://152.136.109.23:8765/api/health` 返回 `ok:true`；同时 `http://152.136.109.23/` 与 `/admin/` 仍 200。

#### P0-2 客户端内置云端地址 + 电视端可配置（代码已完成，待实机验证）
已落地：
- `OnlineApi.java` 新增 `CLOUD_BASE = "http://152.136.109.23:8765"`、`baseSource()`、`checkBaseAsync()`、`scanLanAsync()`；`ensureBase()` 顺序为「手动地址 → UDP 8766 → 内置云端」，移除 `LEGACY_BASE` 旧电脑 IP；失效地址自动清除。
- `Ui.java` / `Pages.java` 设置页保持 `na == ['reload','llmTest']` 不变，按 `‹8›` 打开「服务地址配置」浮层：内置云端 / 局域网扫描 / 遥控器数字输入 IPv4（自动分组与连通校验）；失败页新增「恢复内置云端地址」按钮；全部文案去 Mac 化。
- 49/49 单测通过，签名 APK 构建通过。

原方案细节：
1. 新增 `CLOUD_BASE = "http://152.136.109.23:8765"`（后续绑域名后改为统一域名，建议最终迁到 HTTPS）。
2. `ensureBase()` 顺序调整为：**手动保存地址（health 通过）→ UDP 8766 局域网发现 → CLOUD_BASE（health 通过）→ 清除失效地址并给出明确错误**。不再尝试 `LEGACY_BASE` 旧电脑 IP。
3. 设置页由「只读诊断」升级为「可编辑配置」：
   - 「服务地址」节点：遥控器按键编辑 URL，保存后立即 `healthOk()` 校验，失败则提示并允许回退；
   - 「恢复云端默认」一键清空手动地址；
   - 「重新扫描局域网」保留为可选；
   - 连接状态显示当前来源（手动 / 局域网发现 / 内置云端）与版本。
4. 失败页与引导文案去 Mac 化：不再出现"电脑运行 server/app.py""adb 启动 --es base_url"；改为"检查服务器 `systemctl status shadowing-tv` 与云安全组 TCP 8765"。
5. 保留 `--es base_url` Intent 覆盖作为高级兜底，但不再是必需路径。

#### P0-3 数据与映射随包入库，消除 Mac 生成依赖（已完成）
1. `.gitignore` 已豁免 `data/youtube_corpus.json`、`data/bili_audio_map.json`（其余抓取中间产物继续忽略）。
2. 现有 33 条映射与 764 门语料随包入库；部署时不再从 Mac 上传数据。
3. `server/app.py` 已支持 `SIGHUP` 热重载映射：收到信号后清空直链缓存并重新 `load_bili_map()`，本地实测 `biliMapped` 33 → 34 即时生效，无需重启服务。
4. 15:13 已将新版 `server/app.py` 同步到 `/opt/shadowing_tv` 并重启；云端 `systemctl kill -s HUP shadowing-tv` 实测热重载 33 门生效，语料与映射哈希与仓库一致。

#### P0-4 客户端文案一致性
`Pages.java` 中"电脑 IP""服务端实时解析 YouTube""不落地本地文件"等表述统一为云端 + B 站/YouTube 双音频源口径；设置页数据流说明同步更新（`/api/stream → MediaPlayer` 仍成立）。

### P1 · 音频覆盖与观看体验（脱离 Mac 后的关键体验补齐）

#### P1-1 服务器侧可执行的映射扩充方案（已完成：33 → 64 门）
服务器无法调用 B 站 `view/search`（412），因此把"匹配"拆成两步：
- **离线一次性种子（开发期产出、随包入库）**：`data/bili_catalog_seed.json` 收录 **491 个合集 / 9,101 个分 P**（TED / TEDx / TED-Ed / BBC Learning English 等），包含 `(bvid, cid, duration, part, owner)`；服务器只需用已验证可达的 `playurl` 解析音频，完全不碰 WAF。产出工具：`tools/build_bili_seed.py`（已知合集）、`tools/expand_bili_seed.py`（按课程搜索增量扩展）、`tools/apply_bili_seed.py`（严格匹配写回）。
- **服务器侧自动补录与巡检**：新增 `server/bili_seed.py`，启动与每 6 小时基于静态种子按严格规则补录高置信映射并写回 `bili_audio_map.json`，同时抽样 `playurl` 探活；SIGHUP 可立即触发热重载。`/api/health` 增加 `audioPlayableCount` / `biliPlayurlOk` / `lastMapRefreshAt`。
- **严格判定（零误配）**：仅英语教学/演讲频道；语料标题实词 >= 3；分 P 时长 >= 60 s；时长差 <= 2 s 且英文标题词覆盖 >= 0.75、领先次优组 >= 0.15；标题覆盖 >= 0.85 且时长差 <= 3 s 的强匹配可放宽；同一 `(bvid, cid)` 只分配给一门课。开发期人工审核并剔除 3 条低分误配。
- **结果**：音频可播放课程 **33 → 64 门（+94%）**，分布为 TED-Ed 33、BBC Learning English 15、TED 7、TEDx Talks 1 等；云端实测 3 个频道抽样均 206 / `audio/mp4` / 0.5–0.8 s。
- **未达 150–250 门目标的原因**：B 站大量英文课程搬运改为纯中文标题，而服务器侧被 WAF 412 拦截无法调用 `view/search`，无登录态亦拿不到字幕列表（`player/v2` 返回空），无法做文本指纹或语义对齐。为坚持"误匹配为零、字幕时间轴不偏移"，放弃仅凭时长碰撞的放宽匹配。后续若在服务器配置可访问 B 站 `view/search` 的出口或带登录态字幕，可在不改协议的前提下把种子与映射继续扩充。

#### P1-2 音频可用性前置到 UI，消除"点了没声音"
- 服务端 `/api/catalog` 与 `/api/video` 已提供 `audioSource`，并新增精确可播标记 `audioPlayable`（映射命中或 YouTube 可达时为 true）与 `meta.audioPlayableCount`（已部署云端，实测 64 true / 700 false）。
- **已完成「仅看可播放」筛选**：在课程网格页（在线语料册）左侧筛选栏新增第 5 行「音频」（胶囊 `全部` / `仅看可播放`，action=`filterAudio`），默认关闭、会话内保持、遥控器 ‹↓› 可达、‹←→› 切换 + ‹OK› 应用；组合来源/分级/时长/主题与档位隐藏过滤，结果为空时给出切回「全部」提示；`info` 追加 `onlyPlayable=` / `playableTotal=`（原有字段顺序不变）。首页（home）在线服务卡片与语料册快捷卡展示「音频可播 N」并引导到语料册筛选。
- **已完成 P1-2 剩余项（2026-12-28）**：
  1. **卡片角标**：语料册封面左下角加「可跟读音频」（青）/「仅字幕练习」（琥珀）角标，与右下时长不重叠；`Shelf.audioBadge()` 统一文案。视频小节地图页头部也展示该标签。
  2. **开练前提示 + 换课按钮**：视频分段页右侧栏对无音频课程展示原因卡（云服务器不可达 YouTube 且未映射 B 站音频）和「换一门可播放课程」按钮；跟读主屏在无音频源或取流失败时，将右下「本步要点」卡切换为提示卡（中文说明 +「换一门可播放课程」主按钮 +「重试当前课程音频」），状态胶囊显示「无音频源 · 仅字幕练习」，进入无音频课时焦点自动落在换课按钮上，句子队列照常可浏览字幕。
  3. **换课选片规则**：`Shelf.nextPlayable(preferred, fromId, fallback)` 优先在当前语料册筛选条件（含档位可见性）内从当前课程之后取下一门可播课（环绕一圈），无则回退全库可播课；全部不可播时提示。action=`switchPlayable` / `retryAudio`，事件 `EVT switch_playable`。
  4. **502 与 `/api/stream` 友好化**：服务端 `/api/stream` 对 `available:false` 由 HTTP 200 改为直接返回 **502** `{"error":"audio_unavailable","audioPlayable":false,"detail":...}`（公网实测约 47 ms 返回）；客户端 `OnlineApi.fetchStream` 同时兼容旧版 200 `available:false` 与 502 `audio_unavailable`，提供 `isAudioUnavailable()` / `friendlyStreamErr()`，UI 不再向用户展示 `what=1 extra=...` 原始播放器错误码。跟读页 `info` 追加 `audioPlayable=` / `audioWarn=`，原有 `na[:6]` 与节点顺序保持不变。
  - 验证：纯 Java 单测 **50/50**（扩展 `onlyPlayableFilter` 覆盖角标与 `nextPlayable` 环绕/回退/null），APK 构建通过；服务端已部署云端并验证未映射 502 / 已映射 200 / 现有 80 站点 `/` 与 `/admin/` 200。**实机 adb 仍离线**（`192.168.31.149` / `192.168.1.6` offline、ping 不通），未做电视实机 e2e，待电视回网后安装验证。

#### P1-3 服务端音频链路加固
- `bili_audio_url()` 直链缓存加容量上限（LRU，如 200 条）与到期前异步预刷新，避免并发抖动。
- `/api/audio` Range 透传增加并发上限与超时，403 自动刷新直链并重试一次（已实现基础版）。
- `/api/health` 增加 `audioPlayableCount`、`biliPlayurlOk`、`lastMapRefreshAt`、`lastAudioError`，便于电视端设置页展示与运维巡检。
- 保留 YouTube 兜底与 `BILI_DISABLED=1` 开关；YouTube 不可达时继续 1 ms 快速失败，不阻塞 UI。

### P2 · 两端自治与长期演进

#### P2-1 服务器侧一键发布与回滚
在 `/opt/shadowing_tv/tools/deploy.sh` 提供服务器本机流程：备份当前目录 → 解压新包 → `py_compile` 校验 → `systemctl restart shadowing-tv` → 等健康检查 → 失败自动回滚。所有后续更新只需 SSH 执行一条命令，无需 Mac 参与。

#### P2-2 客户端 OTA 与版本联动
- 服务端新增 `/api/version`（客户端最低版本、APK 下载路径、更新说明）与 `/api/apk`（下载签名 APK）。
- 电视端设置页新增「检查更新」：检测到新版本提示升级，下载后调用系统安装器（或提供 U 盘升级指引作为降级方案）。
- APK 产物纳入 Release 资产，服务器可定期从 GitHub Release 拉取校验后提供给电视。

#### P2-3 语料更新改为受控导入
不再假设服务器能跑 Node + yt-dlp 从 YouTube 抓字幕。语料更新以「静态语料包发布 → 服务器导入 → 热加载目录」方式进行，可在服务器本地完成，无需开发机。

#### P2-4 可选增强
- **仅字幕课程的降级示范**：若后续配置 TTS 服务，可为无原声课程提供合成朗读示范（UI 明确标注「合成语音」），不冒充原声。
- **多电视并发**：服务端无状态目录 + 内存直链缓存天然支持多台电视；按电视端本地 SharedPreferences 隔离学习进度与生词本，无需账号系统。
- **HTTPS 与域名**：云安全组放行后，建议绑定域名并启用 TLS，替换内置 HTTP 地址，避免公网明文传输。

---

## 5. 改造文件清单与影响面

| 文件 | 改动 | 影响 |
|---|---|---|
| `tv/app/src/android/com/fubao/shadow/data/OnlineApi.java` | 内置 `CLOUD_BASE`、调整发现优先级、移除旧 IP 兜底 | 启动自动连云端 |
| `tv/app/src/android/com/fubao/shadow/ui/Pages.java` | 设置页地址编辑/恢复默认/自测；失败页去 Mac 化；音频角标与「仅看可播放」 | 遥控器可完成全部配置 |
| `tv/app/src/android/com/fubao/shadow/ui/Ui.java` | 处理设置页新增 action 与 `STATE`/`EVT` 协议（保持 e2e 字段兼容） | 不破坏现有测试协议 |
| `server/app.py` | 映射热重载、直链 LRU/预刷新、健康字段扩充、可选 `/api/version` | 服务器自治 |
| `.gitignore` | 豁免 3 个随包数据文件 | 数据与代码同版本管理 |
| `data/bili_catalog_seed.json`（新） | B 站合集分 P 静态种子 | 支撑服务器侧增量匹配 |
| `tools/deploy.sh`（新，服务器侧） | 备份 → 校验 → 重启 → 健康检查 → 回滚 | 一键运维 |
| `tools/match_bili_audio.py` | 保留为开发期生成种子的工具，不再属于运行时依赖 | 职责边界清晰 |
| `tv/docs/README.md`、`tv/docs/API.md`、服务器 `DEPLOY.md` | 同步双端部署与运维说明 | 文档一致 |

单测与 e2e 约束：`traceState()` 字段与 `reg(action, data, label…)` 的 action/label/顺序保持不变，仅新增可选节点，确保 49 项单测与 171 项 e2e 断言兼容。

---

## 6. 验收清单（全程不使用 Mac）

1. 云控制台放行 TCP 8765；在任意终端 `curl http://152.136.109.23:8765/api/health` 返回 `ok:true`、`videosReady=764`、`biliMapped>0`。
2. 电视安装新版 APK，开机不输入任何地址即进入 764 门课程目录；设置页显示「内置云端」来源与连通正常。
3. 用遥控器在设置页输入错误地址 → 提示连接失败 → 点「恢复云端默认」→ 恢复正常。
4. 播放 3 门已映射课程：`/api/audio` 206 / `audio/mp4`、首包 < 1 s、无卡顿；完成一句 7 步法跟读与评分。
5. 打开 1 门仅字幕课程：UI 提前显示「仅字幕练习」，不出现静音报错；「仅看可播放」筛选可用。
6. 服务器执行 `systemctl restart shadowing-tv` 与映射热重载后，电视端刷新目录正常；`exhand-offline.service` 与 80 端口站点始终 200。
7. 服务器 `deploy.sh` 走一次发布与失败回滚演练；单测 49/49 通过。

---

## 7. 风险与缓解

| 风险 | 影响 | 缓解 |
|---|---|---|
| 云安全组 8765（已解决） | 原 P0 阻塞 | 2026-12-28 14:55 已放行并公网全链路实测通过 |
| 22 / 80 端口异常（已恢复） | 15:13 复测 SSH 公钥登录成功、`/` 与 `/admin/` 200，未对现有站点做任何改动 | 若再次出现「TCP 可连、无响应」，按第 6 节在本机查 `systemctl status exhand-offline sshd`、`curl 127.0.0.1/`、`iptables -S` |
| 服务器 SSH 波动 / 被限流 | 运维中断 | 已配置免密公钥；必要时通过云控制台 VNC 登录 |
| B 站搬运视频下架或直链 403 | 单门课程无法播放 | `playurl` 直链缓存短时有效 + 403 自动刷新；每日巡检映射并标记失效，电视端及时显示「仅字幕」 |
| 公网 HTTP 明文 | 隐私与内容安全 | 绑定域名 + HTTPS；电视端 `CLOUD_BASE` 随之切换 |
| 随包语料体积（13.9 MB） | 入库与同步成本 | 可接受；Git 单次提交体积可控，部署包 tar 压缩后约 5–6 MB |
| 客户端构建仍需要开发环境 | P2 阶段改客户端时受限 | 运行时已完全脱离 Mac；若需在服务器上构建 APK，可后续评估容器化构建链，非当前必需 |

---

## 8. 推荐执行顺序

1. **已完成**：放行云安全组 TCP 8765；22/80 恢复；P0-2 / P0-3 / P0-4 代码与云端部署均完成，49/49 单测通过，Release APK 已同步。
2. **待实机**：电视安装新版 APK，验证开机自动连云端与按 `8` 切换/校验服务地址。
3. **P1-1 + P1-2 + P1-3**：扩充映射种子与服务器侧增量匹配、UI 音频角标、服务端加固。
4. **P2**：服务器一键发布脚本、OTA、域名/HTTPS。
