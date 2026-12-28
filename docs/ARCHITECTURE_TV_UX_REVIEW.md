# 鹦鹉跟读 TV 架构、性能与电视交互专项评估报告

> 评估日期：2026-12-28 · 基线版本：v1.4.0（提交 `6c3b2ab` 之后）
> 结论先行：当前客户端功能完整、纯 Java 核心层（core）边界清晰可单测，但 UI 状态机（`Ui.java` 近 3000 行）和绘制层（`Pages.java` 近 2500 行）已形成明显的「上帝类 + 补丁叠补丁」结构。多处交互按「原型网页 / 键盘调试」逻辑设计（数字键全局跳页、返回写死路由表、设置页靠隐藏数字键 8、覆盖海外图床封面），不是按 3 米距离 + 遥控器方向键的习惯设计。
> 本次已完成一批高价值、可验证的去补丁与体验优化（详见第 4 节），纯 Java 单测 **53/53 通过**，APK 构建通过。电视当前 adb 离线，实机 e2e 未执行；`e2e_tv.py` 已同步更新断言并补充新用例，待电视回网后补跑。
> **第二轮更新（同日后续）**：第 6 节原留作「下一迭代」的 `Ui` 拆分、`Pages` 按屏拆分**已全部落地完成**；并按用户实际硬件遥控器（**仅 ↑↓←→ / OK / 返回 / 设置 / Home**）完成了五向键全面适配，删除全部隐藏快捷键依赖。详见文末 **第 7 节**。

---

## 1. 量化审计结果

| 维度 | 现状实测 | 问题定性 |
|---|---|---|
| `Ui.java` 规模 | **2,993 行、150 个方法、95 个 public 字段、29 个 boolean 开关** | 上帝类：数据加载、流播放、录音评分、语音指令、AI 解析、浮层控制、导航返回、调试日志全部耦合在一个类 |
| 超长方法 | `dispatch` 137 行（纯 `switch` 转调 + 部分内联回调）、`onKey` 109 行、`executeVoice` 94 行、`show` 80 行、`traceState` 57 行 | 新增功能靠往 switch / 大方法里继续塞 `else if` 扩展 |
| 浮层状态表达 | 6 个布尔字段（`wordOpen / aiOpen / loopOpen / menuOpen / voiceOpen / serverSetupOpen`）+ `aiShowPrompt` 子状态 | **同一个「当前浮层是什么」在代码里被写了 5 遍不同表达式**，且彼此不一致（见 2.1） |
| 调试追踪 `traceState()` | 在 `Ui` 中被显式调用 **128 处**；`Pages.draw` 末尾另有一处状态变化自动追踪 | 每次按键输出 **2 条** `STATE` JSON（按键后节点未重建先打一条旧 fl/fa，下一帧重绘后再打一条新的）；每次全量遍历全部节点建 `LinkedHashMap` 拼 `nac`，语料册 764+ 节点时每按一次方向键拼约 3 KB 字符串并 `Log.i`（主线程 logcat IPC 阻塞） |
| 节点对象分配 | `Pages.reg()` 每次 `new Node()`；语料册注册全部课程节点（764 个） | 每次重绘（播放进度约 30fps）每帧分配 **764 个 `Node`** + 764 次字符串截断分配，持续制造 GC 抖动 |
| `Kit` 绘制分配 | `textL` 每次 `tp.getFontMetrics()`（无参版每次 new `FontMetrics`）；`ellipsize` 每次 `new TextPaint` + `TextUtils.ellipsize`；`layout` 每次 `new TextPaint` + 构建 `StaticLayout`（native 排版）；`gradRound` 每次 `new LinearGradient`（native Shader 对象） | 一帧几十段文本 + 数十个圆角渐变 + 764 次卡片标题 ellipsize，绘制期对象分配量大。`StaticLayout` 是最贵的项目之一，连固定不变的说明文字都每帧重排 |
| 封面加载 `ThumbLoader` | URL 写死 `https://i.ytimg.com/...`（YouTube 图床，国内电视不可达）；`pending` / `failed` 为裸 `HashSet` 跨主线程与工作线程读写；失败一次**永久拉黑**；单张失败串行尝试 4 个 URL | ① 跨线程 `HashSet` 竞态（经典并发隐患）；② 每张封面最坏阻塞下载线程 20–28 秒，几屏卡片就排满任务队列；③ 一次超时永久不显示封面，网络恢复也不自愈 |
| 返回导航 | 无返回栈，`handleBack()` 写死路由表 | 从语料册第 N 行点开课程后返回链被强制改成 `practice → section → video → shelf → home`（**4 次返回**），且每次 `show()` 把 `pageScroll=0, foc=0` 清零——回到 764 门课的语料册直接弹回最顶筛选项 |
| 遥控器媒体键 | `MainActivity.mapKey` **未映射任何媒体键** | 电视遥控器上的 ▶/⏸、快进、快退按键按下完全无反应 |

---

## 2. 典型「代码叠代码、补丁套补丁」病灶

### 2.1 浮层布尔各自为政，补丁没补全
- `anyModal()`、`closeAllModals()`、`handleBack()`、`onKey()`、`traceState()`、`Pages.draw()` 共 6 处各自手写布尔列表。
- 后续加 `serverSetupOpen` 时：`anyModal()` 加了，`Pages.draw` 加了，但 `traceState` 的 `"modal"` 字段忘了加（导致日志里浮层开着却报 `modal=""`）；`onKey` 顶部的 `V`（语音）、`menu`、`T` 快捷键守卫没排除 `serverSetupOpen`（在配置地址浮层上按 V 会再叠一个语音浮层）。
- `openMenu` / `openVoice` 手动写 `wordOpen=false; aiOpen=false; loopOpen=false;` 而不调统一互斥，漏了 `serverSetupOpen` 和 `voiceOpen` 的清理。而 `openWordByText` 与 `openAi` 又是刻意允许叠加（`word + ai`）的——两种规则混用布尔字段无法表达。
- **本次治理**：新增唯一事实源 `Ui.modalName()` 与 `closeTopModal()`，`anyModal()` / `traceState` / `Pages.draw` 的 `modal` 布尔和 `modalId` 全部收敛到 `modalName()`；所有非叠加型浮层打开统一先走 `closeAllModals()`（`word + ai` 的刻意叠加由 `openAi` 自身保持，不动）；`onKey` 补全 `serverSetupOpen` 守卫。

### 2.2 测试驱动出「隐藏快捷键」补丁
- `pageSettings` 只有 `['reload', 'llmTest']` 两个节点。早期加了服务地址浮层，但为了**不改动 e2e 的 `na == ['reload','llmTest']` 精确相等断言**，没有加可见按钮，而是绑到隐藏数字键 `8` 上，并在界面上写一行小字「‹8› 服务地址配置」。
- 结果：普通用户不会想到进设置还要按数字 8；设置页左下大片空间只画一个「重新加载」按钮，底部小字写着「OK 重新 GET /api/catalog」。
- 同时 `reload` 画在左下、`llmTest` 画在右上，注册顺序却是 `reload → llmTest`（屏幕空间顺序错乱），导致按 `↑` 斜跨 860px 跳焦点。
- **本次治理**：设置页底部直接放可见可聚焦按钮「服务地址与连接」（紧邻「重新加载」右侧，注册顺序第 2 位），保留按 8 兼容，同步更新 e2e 的 `na` 断言并在 e2e 中新增「方向键找到按钮 → OK 打开 `modal=server` → 返回关闭」闭环测试。**界面回归电视可用性优先，测试断言跟着正确行为改，而不是让产品绕着断言长。**

### 2.3 状态追踪补丁叠补丁
- 最初在每个动作末尾手动调 `traceState()`；后来发现按键后节点列表还没重建，`fl/fa` 是旧节点的，于是在 `Pages.draw()` 末尾又补了一个自动 `traceState()`。两处都没删 → 每次按键双份长日志 + 每帧无条件全量拼 `na/nac`。
- **本次治理**：`traceState` 的 `na` / `nac` 改为按 `nodesEpoch`（每帧 `Pages.draw` 重建节点时 +1）缓存，节点未重建时直接复用已拼好的 JSON 串，CPU 开销从 O(N·L) 降为 O(1)。保留手动 `traceState()` 以维持 `playing` 等不在 draw 比较条件里的字段及时上报，e2e 协议字段一字不删。

### 2.4 文案和实现脱节（历史残留）
- 设置页性能卡写「刷新方式：Choreographer 帧回调 + 按需 invalidate」，实际代码是 `ShadowView` 用 `Handler.postDelayed(ticker, 33)` 轮询——早期改过绘制驱动方式但忘了改文案。
- 设置页底部「数据流说明」写了 6 条带 `GET /api/stream/<id>`、`AudioRecord 50ms 能量包络`、`ACTION_ASSIST` 的研发文档式说明，混在面向用户的设置页里。
- 首页眉标题残留原型代号「C 在线形态」，右下写「按 1–9 / 0 快捷切页 · V 语音指令」，跟读页底部提示条一行 70+ 字让小屏 3 米外根本看不清。
- 占位封面用 Unicode 字符 `"▶ "` 冒充图标（违反自身 `Kit.icon` 规范）。
- `MainActivity.startListening` 里三元表达式 `mode == null ? LANGUAGE_MODEL_FREE_FORM : LANGUAGE_MODEL_FREE_FORM`（两边相同，死分支）。
- `Ui` 里存在 `@SuppressWarnings("unused") private static void unused() {}` 空方法。
- **本次治理**：以上全部清理或改写为真实实现/用户向文案。

### 2.5 数字键全局跳页造成数据污染（本次修复的真实 Bug）
- 原规则把 `0–9` 映射到 `PAGES[d-1]`（`0`→设置、`8`→小结 `summary`），在**任何非弹窗页面**按数字都直接跳。
- `show("summary")` 内部有副作用：`progress.markDone(curVideo.id, secIdx); saveProgress();` —— 用户在任意页面（比如跟读中）误按遥控器数字 **`8`**，就会把一个根本没练的小节标记为「已完成」并写进学习记录！按 `3` 跳进 video、`6` 跳进难点、`7` 跳进评分对比也都没有当前上下文。
- **本次治理**：数字快捷键收敛为 5 个无歧义入口：`1` 首页 / `2` 语料册 / `5` 继续跟读 / `9` 学习记录 / `0` 设置（外加设置页内 `8` 打开服务地址浮层）；并在 `practice` 与 `listen` 播放页完全屏蔽数字切页防误触。

### 2.6 重复回调与内联分支
- `startStreamOpen` 里 `onError` 与 `fail` 两个回调各复制一份约 12 行的失败状态重置代码，仅判定字段有细微差异，后续改一处漏一处。
- `menuItem` 8 个 `else if` 每个分支重复写 `menuOpen = false; ... foc = 1; host.invalidate(); traceState();`。
- **本次治理**：分别提取 `handleStreamError(...)` 和统一收尾段，分支内只写差异逻辑（未识别的菜单 key 不会误触发重绘副作用）。

---

## 3. 显示与交互的电视习惯符合度评估

### 3.1 做得符合电视习惯的部分（保留）
- 1920×1080 设计稿等比缩放、深色低蓝光背景 + 高对比度前景、**10-foot 四层橙色焦点环**（发光 + 深色衬边保证亮图上仍清晰），比很多机顶盒应用清晰。
- 节点自绘坐标即焦点矩形，`nearest()` 使用几何距离（副轴 1.6 加权 + 同行优先）而非盲目线性遍历，基本能避免焦点乱跑；`setF` 后自动 `ensureVisible` 滚动视口。
- 跟读主屏收敛为 4 个胶囊（重听 / 主操作 / 跟读评分 / 更多）+ 上一句/下一句，核心跟读动线短。
- 键帽提示条（`hint`）把方向/OK/返回画成遥控器按键帽，方向直观（本次只精简字数，保留样式）。
- 深链与系统语音搜索（`MEDIA_PLAY_FROM_SEARCH`）可用，适合电视语音入口。

### 3.2 不符合电视习惯的部分与本次优化（改动前后对比）

| 场景 | 改动前（补丁后行为） | 改动后（电视习惯） | 按键步数变化 |
|---|---|---|---|
| 从语料册第 6 行卡片点 OK 开练后想换一门 | 按返回 → 被强塞进「句子清单」→ 再返回「视频地图」→ 再返回「语料册且滚回顶部第 1 行」 | 按 **1 次返回**直接回到语料册，**滚动位置与焦点仍停在那张卡片上** | **4 次 → 1 次**（且不用重新往下翻） |
| 设置里想改服务地址 | 只能背隐藏快捷键「按 8」 | 设置页可见按钮「服务地址与连接」，方向键选中 OK 即开（按 8 仍兼容） | 暗键 → 可见直达 |
| 播放中误按遥控器数字键 | 直接跳走打断跟读；按 `8` 甚至把未练小节标记为已完成写盘 | 跟读 / 泛听页屏蔽数字跳页；删除 `3/4/6/7/8` 无上下文跳页 | 杜绝误操作与数据污染 |
| 首页误按返回键 | **直接退出整个应用**（课程播放中断） | 第一次提示「再按一次 ‹返回› 退出鹦鹉跟读」，2.5 秒内连按第二次才退出 | 1 次误退 → 双击确认 |
| 遥控器上的 ▶/⏸、⏪、⏩ 键 | 完全无反应 | 跟读页直接控制播放/暂停与切句（⏪ 上一句 / ⏩ 下一句）；泛听页暂停/继续 | 找胶囊 3–5 键 → **专用键 1 次** |
| 浮层打开时按 V / 菜单键 | 可能与设置浮层互相叠层（多布尔并存） | 互斥收敛 + 守卫拦截，返回键始终先关最上层浮层 | 行为可预期 |
| 首屏底部提示与设置页文字 | 首页 1–9/0/V/T/M 一堆键盘快捷键；跟读底栏 70+ 字；设置页 6 条接口文档 | 只保留方向 / OK / 返回等真实遥控器按键；设置页改为 3 条白话说明；技术诊断指标收在右栏 | 认知负担显著降低 |
| 封面图不可达（国内网络拉不到 ytimg） | 后台每张卡最坏 20–28s 串行超时，失败一次永久不加载；占位图是字符「▶」 | 超时/连接拒绝/未知主机即刻熔断 10 分钟（秒开本地占位封面，不占后台线程队列）；占位封面改为品牌渐变 + 播放矢量图标 + 频道名；失败项 60s 冷却可自愈重试 | 滑动不掉帧、不卡加载 |

### 3.3 本次刻意**保留未动**的交互（附原因）
- **跟读页按 `↑` 进入选词模式（再按 `↑` 退出并回主按钮）**：严格说这有点学习成本，但选词查词是核心学习闭环，已有成熟的方向键流程和 e2e 覆盖；改成纯几何上移反而需要重设一整套选词入口。后续若改，建议在「更多」菜单保留选词入口的同时，增加「句子文本本身可聚焦、OK 选词」的方式，再下线暗键。
- **首页 10 个节点（含 2 个「语料册」入口）与 `openReal` 点卡片直接开练第 1 节**：e2e 对首页 `na` 数组精确断言、对卡片 OK 直接开练有核心流程断言，且「卡片 OK 直接开练」本身符合电视「一键直达内容」的习惯，予以保留。

---

## 4. 本次落地的架构与性能优化清单

1. **`Kit.java`（绘制期分配治理）**
   - 复用 `Paint.FontMetrics`（`tp.getFontMetrics(fm)` 替代每次 new 实例）。
   - `ellipsize` 增加 `LruCache<String, String>(256)` 缓存并复用同一个 `ellPaint`（不再每次 `new TextPaint`）。
   - `layout` 增加 `LruCache<String, StaticLayout>(96)` 缓存（key 含文本内容与全部排版参数），消除固定文本每帧重排和 native 对象分配。
   - `gradRound` / `fillRoundGrad` 增加 12 槽 `LinearGradient` 小缓存，避免每个主按钮每帧新建 native Shader。
2. **`Pages.java`（节点对象池与几何对象复用）**
   - 新增 `nodePool` + `nodePoolIdx`：每帧 `ui.nodes.clear()` **之后**复位游标（保证不污染旧引用），`reg()` 优先复用池内 `Node` 实例。预热后语料册 764 节点每帧 **0 次 `new Node()`**。
   - 卡片裁剪 `Path` / `RectF`、封面绘制 `Rect` / `RectF` 提为字段复用（`reset()` / `set()`）。
3. **纯 Java 导航辅助类 `core/TvNav.java`（新增，可 JVM 单测）**
   - 跟读返回来源判定（含 `hard/compare` 内部回退不覆盖来源的边界）、语料册滚动/焦点位置记忆、首页 2.5s 双击退出确认状态机。
   - 配套单测 `TvNavTest`（3 组用例覆盖多来源切换、位置恢复条件、超时/连按边界），已接入 `run_unit_tests.sh`，总单测从 50 升至 **53**。
4. **`Ui.java` 收敛**
   - `modalName()` / `closeTopModal()` 统一浮层状态与返回优先级（顺序保持 e2e 原约定：提示词 → AI → 单词卡 → 选词，浮层判定顺序 `server → voice → menu → ai → word → loop`）。
   - `show()` 记录来源并处理语料册位置恢复（延迟到 `Pages.draw` 节点重建后通过 `applyPendingFocus` 定位到 `action + data` 匹配的节点并 `ensureVisible`）。
   - `traceState()` 的 `na/nac` 按 `nodesEpoch` 缓存；`modal` 字段统一走 `modalName()`。
   - `handleStreamError()` 合并取流/播放错误回调重复逻辑；`menuItem()` 去重。
   - 新增媒体键处理（`playpause/play/pause/ff/rewind`），浮层打开时不穿透底层。

---

## 5. 验证状态（如实说明）

- 纯 Java 单测：**53 / 53 通过**（`./tools/run_unit_tests.sh`）。
- APK 构建：`build_apk.sh` 通过（aapt2 → javac → d8 → zipalign → apksigner 全链路无错误）。
- `tools/e2e_tv.py`：已同步更新 3 处（卡片开练后原位返回断言、保留 section/video 深链显式覆盖、设置页 `na` 与新增「服务地址」按钮闭环），`python3 -m py_compile` 通过。
- **未做实机 e2e**：测试电视 `192.168.31.149:5555` 与 `192.168.1.6:5555` adb 均为 `offline`（ping 不通）。未伪造实机帧耗时或截图结论；本次的性能收益（对象分配减少、Layout/ellipsize 缓存命中率、实际 `lastDrawMs` 下降幅度）建议电视回网后通过设置页「渲染与性能」指标与 e2e 对比确认。
- 服务端本次无代码改动（仅客户端与测试脚本），云端服务未重启，`shadowing-tv.service` 持续运行。

---

## 6. 尚未实施的中长期重构建议（下一迭代候选）

以下是更深层的结构问题，因改动面大、当前无实机回归环境，本轮**不做盲目大拆**：

1. **拆分 `Ui.java` 为按域控制器（✅ 已在第二轮落地，见第 7 节）**
   - 抽出 `PracticeSession`（播放状态、7 步推进、`startStreamOpen`/`handleStreamError`、与 `StreamPlayer`/`Recorder` 交互），`Ui` 只持有引用并转发事件。
   - 抽出 `ModalManager`（把 6 个布尔彻底替换为单一 `enum Modal { NONE, SERVER, VOICE, MENU, AI, WORD, LOOP }` + `Stack<Modal> modalStack` 天然支持「单词卡 → AI 解析 → 提示词」的父子层叠，不再需要 `wordOpen && aiOpen` 布尔组合魔法）。
   - 抽出 `VoiceAssistantController`（`voice*` 的 10 个字段 + `executeVoice`/`onVoiceResult` 约 400 行逻辑）。
   - 前置条件：电视在线后先跑一次完整 e2e 建立基线（171+ 断言），每抽一个模块跑一次实机回归。
2. **拆分 `Pages.java`（✅ 已在第二轮落地为 175 行协调器 + `PageBase` + 20 个独立页面/浮层文件，见第 7 节）**：原问题描述：按页面拆为 `ShelfPage`、`PracticePage`、`SettingsPage` 等包内类，共享 `PageCtx`（Kit、reg、chip、card 工具）。当前 `pagePractice` 194 行、`pageShelf` 176 行、`modWord` 145 行单文件内联，阅读与改动冲突成本高。
3. **完整导航栈（Back Stack）替代剩余写死路由**：本轮先解决了跟读来源与语料册位置恢复两个最痛点；`words/stats/settings/review` 从非首页跳入时的返回目标仍是写死回首页，可后续用轻量栈（存页面 + 滚动 + 焦点 action/data）统一。
4. **封面图国内可达性根本方案**：熔断与本地占位只解决了「不卡」，未让非 B 站课显示真封面。可选：① 对映射了 B 站音频的课程，在采集 `bili_audio_map.json` / `bili_catalog_seed.json` 时把 B 站封面地址（`i0.hdslb.com`，国内 CDN 电视直连可达）一并存下并下发；② 或云端若后续具备合规海外出口，在服务端增加 `/api/thumb/<vid>` 代理并做 7 天磁盘缓存。
5. **`TraceState` 调试通道与生产解耦**：目前大量 `traceState()` 与 `Log.i` 常驻主线程。建议后续加 `DEBUG_TRACE` 开关或仅在有 adb 连接/测试 Intent 开启时输出完整 `na/nac`，生产环境只记关键事件。

---

## 7. 第二轮落地：Ui / Pages 真拆分与五向遥控器适配（2026-12-28）

### 7.1 拆分前后结构对比（不是继承叠代码）

采用**组合模式 + 平级页面对象**，未采用「`Ui` 继承 `UiPart1` 继承 `UiPart2`」或「`Pages` 多层子类互相继承」这种换汤不换药的多层叠代码做法：

| 模块 | 拆分前 | 拆分后 |
|---|---|---|
| `Ui.java` | **3,082 行**（`Ui` 上帝类） | **1,005 行 `public final class Ui` 门面**：保留字段、常量、`Host`/`HardItem`、构造函数、薄委托方法与少量自包含持久化/互斥方法；165 个原方法名零丢失、`public` 可见性零丢失 |
| 业务控制器（8 个独立包级 `final class`，各持 `private final Ui ui`） | 全部塞在 `Ui` 中 | `UiInputController`(583，按键/寻焦/dispatch/traceState) · `PlaybackController`(730，取流/步骤机/播放/泛听/录音评分) · `WordAiController`(393，选词/生词/AI/复读/更多菜单) · `SessionController`(349，页面切换/返回来源/恢复上次/音频横幅) · `VoiceController`(330，语音识别与指令执行/深链) · `StudyController`(322，复习队列/档位自测/词库缓存) · `CatalogController`(171，目录/语料/健康检查加载) · `ServerSetupController`(103，服务地址浮层/扫描/IP 提交) |
| 控制器间依赖方向 | — | 控制器**互不直接持有引用**，统一经 `ui` 门面调用其公开/包级转发方法，依赖方向清晰无环状互持 |
| `Pages.java` | **2,504 行**（14 个屏 + 6 个浮层绘制内联） | **175 行协调器**（持有实例 Map/字段、逐帧分发、toast/busy/焦点钳制与 trace 触发）+ **`PageBase`(371 行)** + **14 个独立 `*Page.java`** + **6 个独立 `*Modal.java`**（共 20 个平级文件，均直接 `extends PageBase`） |
| 绘制节点隔离 | 靠手动开关判断 | `PageBase.prepare(regOn)` 统一复位节点对象池与 `regEnabled`；浮层打开时底层页 `regEnabled=false`（只画背景不进节点），浮层页独立注册自己的节点（服务键盘浮层因此稳定为 `n=16`） |
| 纯 Java 可测核心 | 寻焦、无点小数解析混在 `Ui` | `core/SpatialFocus`（空间寻焦算法）与 `core/ServerIp`（屏幕键盘按键编辑与 IPv4 校验）进入纯 Java `core` 包，单测直接覆盖 |

### 7.2 针对用户真实遥控器（仅 五向 + 返回 + 设置 + Home）的优化清单

| 场景 | 原行为（依赖其他按键/隐藏快捷键） | 本轮落地行为 |
|---|---|---|
| 数字键 | `1/2/5/9/0` 全局跳页；设置页 `8` 开服务地址（旧版 `8` 跳小结曾污染完成记录） | `MainActivity` 仍接收数字仅作键盘补充，但 `UiInputController.onKey` **在非服务键盘编辑态一律忽略数字键**，绝不跳页或改数据 |
| 媒体键 / T / M / V / 搜索 / 助手键 | 播放/暂停、快进快退、T 复读、M 录音、V 语音等依赖实体键 | 从 `mapKey` 与 `onKey` **全部移除必需映射**；屏幕胶囊、「更多」菜单与可见按钮完整覆盖 |
| 进跟读选词 | 跟读页按 `↑` 隐式进 `wordMode`（导致想向上移焦点却进了选词） | `↑↓` 一律纯空间寻焦；通过**跟读页可见「选词查词」按钮**（队列标题旁，`foc=6`，action `enterWord`）或「更多」菜单进入；选词中 `←→` 移词光标，`OK` 查词，`返回`/`↑↓` 退出并回到 `primary`（`foc=1`） |
| 首页找设置与语音 | 底部只有 3 个按钮，与上方 4 张快捷卡不对齐；语音只能靠 `V` 或菜单 | 底部改为 **4 个按钮**（生词本 / 学习记录 / 语音助手（可选） / 设置与诊断），与上方 4 张快捷卡同宽（393）同 x 逐列对齐；纯方向键 `↓` 可直达正下方按钮 |
| 改服务地址 | 服务地址浮层靠 `1/2/3` 数字键，手动输入要求盲输无点小数数字串 | 主浮层 3 个可聚焦按钮（`baseCloud / baseScan / baseEdit`）；`baseEdit` 打开 **3×4 屏幕键盘（含 `.` 与 `⌫`）+ 右侧 4 个动作按钮**（填入示例 / 保存并校验 / 清空 / 取消），共 16 节点，预填当前 IP、端口默认 8765、OK 保存调 `/api/health` 校验；返回键分级退回且焦点准确恢复 `baseEdit` |
| 语音无麦克风 | 语音浮层只有 3 个底部按钮，没识别到语音时示例指令只是文本不能点 | 语音浮层新增 **12 个 `voiceExample` 可聚焦按钮**（示例文本点选即执行）；底部原 3 按钮仍为节点 0/1/2 且默认焦点 `foc=0`；点选示例时先 `stopVoiceRecognition()` 防止迟到识别结果二次触发 |
| 浮层寻焦 | 旧 `nearest` 只按简单几何距离，AI 浮层两个并排底部按钮按上下总被按钮互跳吃掉 | 抽出 `SpatialFocus`：左右 `scanRow` 同行优先（容差 `max(24, 0.5h)`），半平面按 `|主轴| + 1.6~1.8|副轴|` 加权；AI 浮层上下无邻居时滚动 `aiScroll` 并立即 `invalidate()` |
| 设置键与 Home 键 | 无应用内兜底，用户找不到设置 | `KEYCODE_SETTINGS`（若系统下发）映射 `settingsKey` 进应用设置页（设置页再按打开服务地址浮层）；`Home` 不拦截交还系统回桌面，后台自动暂停与停麦 |

### 7.3 验证状态（严格区分已验证与未验证）

- **纯 Java 单测**：`./tools/run_unit_tests.sh` → **66 / 66 通过**（原 53 + 本轮新增 13：`ServerIpTest` 4 项、`SpatialFocusTest` 8 项（含与 `ServerSetupModal`/`PracticePage`/`VoiceModal` 完全一致的 1920×1080 坐标寻焦路径）、`VoiceCommandsTest` 1 项全示例指令可解析断言）。
- **APK 构建与签名**：`./tools/build_apk.sh` 全链路通过；产物 `tv/dist/shadowing-tv.apk` **266,851 字节**，SHA-256 **`e66e81d074cb6fe0e62080edcc064d73833b2a8a17e183a05d7cace839528402`**（上一轮为 254,563 字节 / `36511ce3…`；类文件增多使 DEX 体积略增）。
- **实机 e2e 脚本同步（未实跑）**：`tools/e2e_tv.py` 已完成适配并通过 `python3 -m py_compile`：首页 `na` 增加 `voiceOpen`；跟读 `na` 改为前 6 项不变 + 第 7 项 `enterWord`；语音浮层 `na` 改为前 3 按钮前缀 + 包含 `voiceExample`；删除全部 `KEYCODE_V` 与数字跳页快捷键（测试脚本快速跳页改用应用自带 `shadowingtv://` 深链辅助函数 `go_page`），新增首页纯五向键到语料册、非键盘页数字键 5/8 忽略、小节清单页按 8/5 不误标完成、跟读页 ↓ 不进选词与 `enterWord` 按钮闭环、语音浮层 ↑ 达示例指令、服务地址 16 节点屏幕键盘完整输入 `6.7` 与返回分级退回（且不改动真实 `base`）等断言。
- **实机 e2e 仍未执行（电视离线）**：截至 2026-12-28 16:48，`adb devices` 中 `192.168.31.149:5555` 与 `192.168.1.6:5555` 均为 `offline`，ping `192.168.31.149` 100% 丢包。未伪造任何实机帧率、节点或截图通过结论；电视回网后先 `adb connect <TV_IP>:5555`、启动云端/Mock LLM 后执行 `python3 -u tools/e2e_tv.py` 即可验证上述新断言。
- **云端服务端**：本轮无服务端代码改动、未重启 `shadowing-tv.service`。实测 `http://152.136.109.23:8765/api/health` 返回 `ok=true, version=1.4.0, videosReady=764, biliMapped=64, audioPlayableCount=64`。
