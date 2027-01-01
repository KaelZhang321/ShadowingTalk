# 复盘 12 · iOS 0.9.3 切句自动播放

## 反馈

用户：「点击下一句可以自动播放」。

## 实现

- 位置：`ios/Sources/PracticeViews.swift` 的 `changeSentence(_:)`。
- 切换句子（上一句/下一句按钮、字幕区左右滑动、锁屏/耳机远程切句）后，在 `persist()` 之后调用 `play()` 自动播放新的当前句。
- 仅当 `canTrain && hasMedia && !holdChinese` 时自动播放。
  - 预览、纯文本、无媒体、录音或评分中不会自动播放。
  - 100LS 第 2 步等待中文字幕时不会自动播放，仍需用户明确选择提前听声音或等待。
  - 完整单元阶段沿用 `manualSentencePlayback = fullUnit`，所以切句后只试听当前句，不会误播整段。
- 句级计数、单句循环、97 遍自动计数与完成弹窗保持 0.9.2 规则不变。

## 验证

- `swiftc ... ios/Checks/main.swift` model checks：PASS，exit 0。
- `xcodegen generate --spec ios/project.yml`：exit 0。
- 模拟器构建：`** BUILD SUCCEEDED **`。
- 真机构建（Team AS9G43Y439）：`** BUILD SUCCEEDED **`，版本 0.9.3（13），`ShadowingLiveActivity.appex` 已嵌入。
- `xcrun devicectl device install app`：App installed 到 Luna_iphone（`com.kael.shadowingtalk.ios`）。

## 未验证 / 边界

- 真机上的自动播放听感、蓝牙耳机/锁屏远程切句与音频会话切换需手动验收。
- 未改变服务端、课程数据、训练规则、SOE 或有道查询。
