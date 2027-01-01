# 私人云资料库 · 首批落地

## 目标与边界

Mac 导入的本地媒体上传到独立服务器后，iPhone 不再依赖 Mac 在线。手机先下载媒体与句子时间轴，再离线播放和练习。媒体由用户提供，不从第三方抓取或补齐内容。

本批使用 **单用户私人资料库**，不是多租户平台。所有云资料接口均需 Bearer token；公网必须通过 HTTPS。新服务与旧 `server/app.py` 分开运行，不能因为新服务加了认证，就把旧服务当作经过保护的接口公开。

## 实现分层

| 层 | 入口 | 责任 |
| --- | --- | --- |
| 云库 | `server/cloud_library.py` | 材料清单、元数据、流式媒体上传、受保护下载、Range 与磁盘配额 |
| Mac 上传 | `tools/cloud_upload.py` | 读取已有媒体、SRT/VTT 或材料 JSON，上传到云库 |
| iPhone | `ios/` | SwiftUI 客户端、连接设置、云目录、下载、离线播放、本地学习状态 |
| 页面演示 | `docs/ios/index.html` | 产品重设计 02 的离线交互原型；模拟数据不代表云服务或原生已实现 |

Mac 上传工具是首批入口，尚非 Mac App 内置的一键发布按钮。只要服务器持续运行，Mac 关机不影响已上传资料；手机完成下载后，断网也能访问本地媒体。前台下载不等于系统后台下载，未完成文件不得标记离线可用。

## 云协议 v1

所有路径前缀为 `/api/cloud/v1`：

| 方法与路径 | 内容 |
| --- | --- |
| `GET /health` | 受保护的服务状态 |
| `GET /materials`、`GET /materials/<id>` | 已上传列表、单份材料详情；详情可包含未完成上传的草稿 |
| `POST /materials` | `{id,title,sections}` 元数据；更新不应清除已有媒体 |
| `PUT /materials/<id>/media` | 原始二进制媒体，明确 Content-Length；首批整文件重传，不承诺上传断点续传 |
| `GET /materials/<id>/media` | 受保护媒体，支持单段 Range 下载 |

清单使用稳定材料与句子 ID。`media` 包含 `filename/contentType/bytes/sha256`；`sections` 包含小节与句子的 `text/translation/startMs/endMs`。文件摘要用于完整性校验，不代替访问控制。

## 启动与使用

1. 按 `server/cloud/README.md` 在服务器配置私有数据目录、环境 token 和 HTTPS 反向代理。不要把真实 token 写入 Git、命令参数或截图。
2. Mac 设置同一 `SHADOW_CLOUD_TOKEN` 环境变量后，执行 `python3 tools/cloud_upload.py --help`，用自己的视频或音频与字幕上传。
3. 按 `ios/` 的工程说明生成并打开 Xcode 工程，在客户端填入 HTTPS 服务地址与 token，读取云端课程并下载。
4. 下载完成后断开网络，确认离线列表、媒体播放、字幕与本地学习位置仍可用；清除手机下载不得删除云端源文件。

没有现成公网服务器地址、域名、TLS 或签名设备时，只能交付本地验证后的代码与部署配置，不能宣称已经上线或真机可用。

### Mac 上传示例

先通过你自己的安全方式把 token 放入当前终端环境，以下命令不包含 token：

```sh
# 上传自己已有的 MP4 与 SRT；改成实际 HTTPS 域名和本地路径
python3 tools/cloud_upload.py \
  --server https://library.example.com \
  --media /path/to/my-lesson.mp4 \
  --subtitles /path/to/my-lesson.srt \
  --title '我的跟读资料' --id my-lesson-001

# 使用桌面材料 JSON，保留句子时间轴与已有译文
python3 tools/cloud_upload.py \
  --server https://library.example.com \
  --media /path/to/my-lesson.m4a \
  --manifest /path/to/custom_courses.json --course-id imp_example \
  --title '我的桌面课程' --id imp_example
```

`/path/to/...` 和域名均为占位符。未提供字幕时可上传纯媒体，手机不生成虚构时间轴；重复相同 `--id` 更新该材料。首批上传为整文件重传，大文件中断后需重试，不是断点续传。

## 本批不承诺的能力

- 学习进度跨端同步、旧 SRS 迁入新云库与多用户账户：后续需要独立协议与冲突/删除传播验收。
- 云端 ASR、翻译、SOE 评测和任意格式转码：沿用桌面能力需要新的经过授权的任务服务，不调用旧 `/api/local/*` 冒充可用。
- App Store 分发、系统后台大文件下载、真机音频打断与锁屏行为：必须另做设备验证。
- 自动公网部署与服务器运维：代码提供启动与反代参考，操作者仍需完成域名、备份、配额监控和密钥轮换。

## 验证原则

后端通过真实临时 HTTP 服务覆盖认证、输入、上传、Range、限额与持久化；上传工具使用临时服务验证字节和转换；客户端以无签名 iOS Simulator SDK 构建验证编译。最终还应以同一测试素材完成上传工具 → 云库 → 下载字节一致性的集成测试。

构建通过不代表模拟器启动通过；当前环境尚无可用 iOS Simulator runtime。详细最终执行结果另见本文件后续验证记录及各模块说明。

## 后续落地顺序

| 顺序 | 交付 | 通过条件 |
| --- | --- | --- |
| 1 | 私人云资料闭环（本批） | 上传用户媒体 → 云目录可见 → 下载摘要一致 → 服务停止后本地文件仍可读取；iOS SDK 编译通过 |
| 2 | 真机离线学习 | 真机下载后开飞行模式播放；来电打断、字幕定位、退出重开进度与清除下载逐项验收 |
| 3 | 学习状态同步 | 基于材料/句子稳定 ID，定义版本、幂等事件、离线队列与冲突规则；两设备离线后重连不丢状态、不重复累计 |
| 4 | 账户及任务服务 | 多用户隔离、撤销授权、配额、云转码/字幕任务、安全评测代理；不得把私人 token 方案直接包装成公共 SaaS |
| 5 | 分发与运营 | 完成签名、隐私声明、用户资料删除、备份恢复演练、上传恢复和下载后台化，再考虑 TestFlight/App Store |

现有 `server/srs_store.py` 的删除墓碑未在读取结果中完整传播，不能以已有 LWW 合并作为第 3 阶段通过依据。七步阶段、100LS 计数和复习评分也不是同一个同步实体，需要分别定义合并语义。

## 首批后端与上传集成验证记录

仓库根目录执行：

```sh
python3 -m unittest server.test_cloud_library tools.test_cloud_upload tools.test_cloud_integration -v
```

结果：**20 tests / OK / 退出码 0**。覆盖认证与旧命名空间隔离、输入边界、草稿隐藏、媒体类型与配额、上传中断清理、完整与 Range 下载、版本替换、重启恢复、写失败保留旧资料，以及慢下载/长上传期间读取服务不被全局锁阻塞。上传端覆盖字幕与 Mac 材料转换、HTTPS/开发 HTTP 限制、不跟随重定向、本地预检后再上传。

整合用例使用程序生成的 2 秒静音 WAV 和两句原创字幕，经实际上传 CLI 发给独立服务，再下载验证字节、摘要、Range；终止服务后仍可读取保存的 WAV。**这是 HTTP 与文件离线闭环，不是 iPhone 实机测试，也未验证真实口语音频和视频解码。** 服务器由测试启动并清理，没有残留后台服务。

整合初跑退出码 1：macOS 临时目录的 `/var` 符号链接被安全校验拒绝；测试改用 `Path.resolve()` 后重跑上述 20 项通过，未放宽服务目录检查。

旧 SRS 定向基线：`python3 -m unittest discover -s server -p test_srs_store.py -v`，**2 tests / OK / 退出码 0**。没有修改旧服务器和 Mac 工程，也未运行全仓测试。

## iOS 与展示验收

原生工程入口、生成及构建命令见 [iOS 开发说明](../ios/README.md)。产品重设计 02 已落地到原生 **0.2 预览**：四 Tab「今天 / 课程 / 复习 / 我的」，统一课程搜索筛选与真实下载状态，旧离线快照与云端新时间轴隔离，全屏专注练习（七步与 100LS 完整单元门槛、遍数反馈、先预览再显式开始、阶段/遍数持久化、本机收藏与会话难句），以及本机收藏驱动的会话复习、连接/存储/大字/减少动效设置。当前证据：`xcodegen generate --spec ios/project.yml` 退出 0（版本 `0.2.0`）；无签名 generic Simulator `xcodebuild` 退出 0 / `BUILD SUCCEEDED`（仅 AppIntents metadata skipped）；扩展后的纯模型检查退出 0 并输出 PASS；源码扫描无录音/麦克风/语音识别 API，`URLSession` 仅在 `CloudService.swift`。这些是编译和纯模型证据，不是模拟器或真机运行结果；详见 [NATIVE_VALIDATION.md](ios/NATIVE_VALIDATION.md)。

产品重设计 02 的演示入口是 [docs/ios/index.html](ios/index.html)，规格见 [DESIGN.md](ios/DESIGN.md)；旧首页归档在 `docs/ios/archive/`，`cloud.html` 原样保留为历史页面且不再从新界面链接。新版页面明确模拟、不联网、不播放真实媒体；此前 27 项/18 项浏览器记录属于旧页面，不代表重设计当前结果。

重设计最终浏览器复验（当前 HTML，含移除本机下载后总容量同步变化）：`python3 docs/ios/validate.py` 退出 0、77 个模板片段；Orca 390×844 五组真实点击 **196/196** 通过，覆盖四 Tab、七步门槛与「再听一遍」、100LS（浏览器实际点击 97 遍确认）、下载/校验/失败/重试、离线快照、连接断开与恢复、资源门控、复习队列与 44px；320/390/430 三宽各 **106/106** 通过无横向溢出、大字与底部 sheet 适配；最终控制台 0 条记录。以上浏览器复验仅针对模拟原型，不包含像素截图人工审阅、VoiceOver、真实播放、Keychain 或真机结果；详情见 [重设计验证记录](ios/VALIDATION.md)，证据保存在会话临时目录，非交付依赖。

原生 0.2 当前仍没有运行验收：本机没有可用 Simulator runtime，未运行模拟器、未安装真机、未配置签名。AVPlayer、Keychain、HTTPS/ATS、真实下载、Dynamic Type 实际布局与 VoiceOver 仍需真实 iPhone 验收。录音/发音评分、AI 精讲、真正 FSRS、跨设备进度/SRS 同步、后台下载尚未实现；七步第 7 步明确提示录音未实现并可手动完成本轮，复习页为基于本机文本收藏的 `ReviewSession` 会话队列，不计算遗忘曲线。

本批没有公网部署、修改 DNS、创建账号或安装手机应用。要真正做到离开 Mac 后持续学习，仍需把独立服务部署在持续在线的 HTTPS 主机，并完成一次真实 iPhone 下载与飞行模式播放验收。
