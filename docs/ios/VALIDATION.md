# 产品重设计 02 · 限定验证记录

## Orca 复现状态一致性修正

主会话已完成浏览器点击并反馈；本 lane 本轮仅修正 `index.html` 的7处状态，不新增能力。重新执行 `python3 docs/ios/validate.py`，最终退出 **0**。在原有检查之外新增实际模板/action 断言：

1. Today主操作由small资源状态派生；cloud/downloading/verifying/failed进入详情，ready/stale进入练习，旧版本显示离线v1。详情小节在媒体未就绪时实际disabled且显示需下载，文本课仍可预览。
2. 七步未满目标的完成sheet显示「第1/2遍完成，还差1遍」及「再听一遍」（关闭回当前阶段），满目标才显示继续；原有100LS完整单元、10遍/97遍与重复确认保护继续通过。
3. 新用户与空库Today保留状态预览；Today复习数字、landing分类由剩余queue计算，退出保留、完成清零、重置恢复。
4. 模拟连接反馈写入状态并重绘底层页面，关闭后我的/Today一致；未连接阻止云下载，离线/云库错误保持更高优先级。反馈面板保留成功/失败文字。
5. 100LS97遍完成页按track与rounds显示「97遍盲跟完成（模拟记录）」；七步不显示该成果。

新增断言使用现有稳定选择器：`continue`、`start=0/1/2`、`sheet=completion/scenarios/connection`、`reviewStart/reviewExit/reviewReset`、`connect=ok/fail`。未增加新的操作入口。此次仍不运行浏览器/原生，真实点击复验由主会话负责。

本轮验证只针对新版 `docs/ios/index.html`，不改原生或服务端。上一轮记录归档在 `archive/VALIDATION-v1.md`；原生历史构建证据保留于 `NATIVE_VALIDATION.md`，**不是本轮新原生 UI 验收**。

## 命令与结果

在仓库根目录执行：

```sh
python3 docs/ios/validate.py
```

最终退出码：**0**。检查内容：

1. HTMLParser 静态标签闭合、唯一 id、无外部资源；内联脚本交由 `node --check -` 检查语法；无网络、音频、麦克风、localStorage/sessionStorage API。
2. 实际页面函数生成的 **77 个 HTML 片段**验证标签配对、id与稳定动作；包括所有页面、场景、资源、阶段、sheet及三类复习卡状态。
3. Node stub DOM 调用实际 action：统一四 Tab、七步字幕与1/2/1/3门槛；100LS1/2/3完整单元门槛、中文等待/明确提前听、3句各10遍与97次独立、重复确认不多加计数、阶段预览/无媒体/无字幕不伪造完成。
4. 复习未揭晓不打分、两档回插/认识移出/结束、出处不改队列、多词范围；下载/校验/失败与离线阻止下载；连接格式/成功/失败；大字与减少动效开关。
5. 静态确认44px主交互基础、52px主按钮、安全区、减弱动效、dialog / aria-modal / inert 等钩子存在。该项不是计算后布局或真实辅助技术验收。

输出摘要：

```text
PASS: static HTML, inline JS syntax, no external assets/network/media/storage APIs, accessibility hooks
PASS: 77 generated UI fragments: balanced tags, stable actions, no external resources
PASS: all action handlers; unified navigation; seven loop gates; 100LS complete-unit gates, Chinese hold, 3x10 independent from 97; duplicate credit guards; preview/no-media/no-subtitle; review reveal/reinsert/end; source queue preservation; phrase range; download/error/connection/accessibility toggles
SCOPE: no browser, native build/runtime, real playback, network, visual or assistive-technology test executed
```

## 限制与主会话浏览器复验

`validate.py` 与设计师 lane 未运行浏览器、真实网络、AVPlayer、Keychain、模拟器或真机，未触发 Swift 构建或后端测试，也未做截图人工审阅、对比度测量、系统动态字体或 VoiceOver。stub DOM 不计算 CSS 布局、不执行真实原生焦点，不能替代浏览器点击验收。

主会话在当前最终 HTML（含移除本机下载后总容量随资料同步变化的修正）上使用 Orca 浏览器 390×844 完成五组真实按钮点击，**196/196 通过**：

1. 四 Tab、今天唯一主操作、44px、dialog/focus/Escape/Tab 与手机场景入口：**28 项**。
2. 下载/校验/失败/重试、七步门槛、未满遍数 sheet 只提供「再听一遍」：**47 项**。
3. 100LS 完整单元、中文等待、3×10 独立、浏览器实际循环 97 遍确认并显示完成记录：**32 项**。
4. 无媒体/无字幕/离线快照、连接断开与恢复、下载数量与总容量同步减少、大字与减少动效：**36 项**。
5. Today 资源门控、未就绪小节禁用、文本预览、复习队列派生与 44px：**53 项**。

320×844、390×844、430×844 三宽各 **106/106** 通过：文档与页面无横向溢出、手机壳与 Tab 栏适配、训练/复习/我的/大字/底部 sheet 几何与按钮 ≥44px。最终 390×844 控制台 0 条记录。证据保存在会话临时目录：`redesign-final-v2-check-{1..5}.json`、`redesign-widths-v2-{320,390,430}.json`、`redesign-final-v2-console.json`、`redesign-validate-final.log`；测试脚本不进入交付仓库。本轮没有采集或人工审阅像素截图；原生重设计实现不在本页模拟原型验证范围。

`cloud.html` 原样保留为历史链接，未纳入本轮新版逻辑验证；新首页不会将用户引向其旧导航。`archive/` 为历史备查，不是新产品规格。**后续原生状态**：`ios/` 已把重设计 02 落地为 0.2 预览，并在 0.3 落地 03 的移动端视觉与交互（四 Tab 今天/课程/复习/我的、专注练习、本机收藏驱动复习等），通过无签名 generic Simulator 构建与扩展纯模型检查；尚无模拟器或真机运行验收，详见 [NATIVE_VALIDATION.md](NATIVE_VALIDATION.md) 与 [RETROSPECTIVE_03.md](RETROSPECTIVE_03.md)。本页 196/196 与三宽 106/106 仍仅代表离线原型的浏览器模拟证据。
