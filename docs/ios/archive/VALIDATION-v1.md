# 限定验证记录

本文件保留上一轮HTML限定检查范围；本轮已另执行原生构建与纯模型检查，最新证据见 `NATIVE_VALIDATION.md`。`validate.py` 当前也检查 `cloud.html` 的静态HTML与JS语法，最终退出0。

执行命令：

```sh
python3 docs/ios/validate.py
```

最终退出码：**0**。输出：

```text
PASS: static HTML nesting, unique ids, no external assets
PASS: node --check - (inline JavaScript)
PASS: no network/audio/microphone APIs
PASS: 44px segmented controls, safe-area, reduced motion, modal semantics
PASS: actual actions: hard/again requeue, review finish, loop counts, subtitle gates, import warning
All focused checks passed. Browser, Swift and server tests intentionally not run.
```

脚本使用标准库 HTMLParser 检查静态文档配对与唯一 id，用 `node --check -` 检查内联脚本，并在 stub DOM 中调用真实 action 函数验证队列、字幕与计数。**不等同于浏览器布局、动态生成 HTML 的完整有效性、真实媒体、网络、iOS 编译或无障碍实机验收。** 原型 API 缺失检查不代表安全审计。

一次中间运行退出码 1：将 segmented 控件 44px 修正合并回原 CSS 后，测试仍匹配旧 override 的完整字符串。已改为匹配对应规则内的 min-height，最终重跑通过；没有把中间失败记成通过。

按任务分工未运行浏览器、Swift 或后端测试；最终 Orca 浏览器实测与截图由主会话负责。PNG 读取因模型不支持图像输入未完成视觉比对。
