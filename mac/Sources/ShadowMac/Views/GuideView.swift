import SwiftUI
import ShadowCore

struct GuideView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("练习指南").font(.system(size: 28, weight: .bold))
                    Text("两条路线打通「听懂 → 拆解 → 跟读 → 复习 → 长期积累」：自由精听练耳朵，七步跟读磨语流。")
                        .font(.callout).foregroundStyle(.secondary)
                }

                SurfaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("1. 先选练习方式：自由精听 or 七步跟读", systemImage: "arrow.triangle.branch").font(.headline)
                        HStack(alignment: .top, spacing: 14) {
                            modeIntroCard(title: "自由精听（工作台模式）", color: Theme.teal,
                                          lines: ["以单句为单位自由点选播放，右侧三页签「逐句 / 全文 / 精讲」",
                                                  "字幕三种模式：英文原文 → 词下释义 → 隐藏字幕（按 G 循环）",
                                                  "支持小节时间轴拖动、A–B 区间循环、单句循环与 ±3 秒微调",
                                                  "适合：第一遍听懂大意、抠难句、对照词义通读全段"])
                            modeIntroCard(title: "七步跟读（经典流程）", color: Theme.orange,
                                          lines: ["保留鹦鹉跟读核心的 7 步状态机：盲听→小声读→同步读→理解→影子读→难点→录音对比",
                                                  "默认遍数 1 / 2 / 1 / 3 自动推进，也可一键切「快练 3 步」",
                                                  "第 7 步先听原声后自动开录，本地生成五维节奏评分",
                                                  "适合：系统攻克一节 12–20 句，形成稳定的跟读节奏"])
                        }
                        HStack {
                            Button("打开当前课程自由精听") {
                                if let s = app.activePractice { s.switchMode(.freeListen) }
                                app.selection = .practice
                            }.buttonStyle(.borderedProminent).tint(Theme.orange)
                            Button("去语料册选课") { app.detailCourse = nil; app.selection = .shelf }.buttonStyle(.bordered)
                        }
                    }
                }

                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("2. AB 区间循环与全文阅读器", systemImage: "a.square.and.b.square").font(.headline)
                        bullet("设 A / 设 B：播放到想精听的起点按「设 A」（快捷键 [），终点按「设 B」（快捷键 ]）；或直接点右侧句子行的 AB 按钮锁定这一句区间循环。")
                        bullet("拖动区间：AB 时间轴下排的双圆点滑块可以直接拖动调整 A、B 边界；「本轮」进度条显示当前循环进度与轮次。")
                        bullet("全文页签：右侧切到「全文」可通读当前小节全部字幕，开启「词下释义」后每个单词正下方显示内置词库的中文短释义；点任意单词弹出完整词根词卡，点时间戳直接播放该句。")
                        bullet("词下释义透明说明：内置词库共 \(app.deck.entries) 词，未收录的专名/术语下方显示「·」，不猜测编造。")
                    }
                }

                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("3. 区间怎么圈、音频怎么截、三遍怎么学、跟读怎么比（v1.3.0）", systemImage: "slider.horizontal.below.rectangle").font(.headline)
                        bullet("统一毫秒区间 [A, B)：B 为排他终点。句子覆盖用「句尾 > A 且句头 < B」推导，多句循环包含句间停顿；点选句子或拖动进度条落在区间外才自动退出循环（不再一点循环内句子就断掉，也不再被进度条改掉 A 点）。")
                        bullet("三种圈区间方式：「设 A / 设 B」快捷键、[ ] 键与播放头标记；AB 轨道独立拖动蓝 A / 蓝 B 圆手柄（动 A 预览起点、动 B 预览终点前一刻）；点「选择区间」依次点首句、末句两步归一。")
                        bullet("字幕偏移与对齐：字幕偏早/偏晚可在字幕菜单按 0.1s 微调（±3s），区间边界、音频截取与词高亮同步平移。")
                        bullet("三遍学习法（自由精听右栏顶部一键切换）：第 1 遍「看懂剧情」用词下释义 + 连续通读；第 2 遍「听清表达」用英文 + 逐句停；第 3 遍「开口模仿」隐藏字幕 + 挑 3–5 句录音对照。也可单独在字幕菜单切换「连续通读 / 逐句停」。")
                        bullet("物理截取与导出：基于本机已缓存的本地音频，用系统 AVAssetReader 直接解码混音成 16kHz 单声道 WAV（不依赖外部 ffmpeg），或用 AVAssetExportSession 把本句 / AB 区间精确导出为独立 .m4a 文件（未缓存音频时如实提示先播放缓存）。")
                        bullet("跟读对照台：录音与抽取原声各自做 40ms 缓冲保护的去头静音（不拉伸语速、保留句中停顿）后叠加波形；免费/优先离线 SFSpeechRecognizer 做本机词匹配（非音素评分），绿=匹配、红=漏读、黄=近似、另列多读词；点已匹配词回听该词录音片段，点漏读词听英文 TTS 示范；拒绝权限或无识别模型时自动降级为纯波形节奏对照。")
                    }
                }

                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("4. 三卡精讲与免 Token 缓存", systemImage: "sparkles").font(.headline)
                        bullet("点工作台「精讲」页签的「精讲这句」或按 P：生成「场景理解 / 表达拆解 / 用法对照」三张卡，每张卡有不同侧重点、易错提醒、例句和中英分段朗读。")
                        bullet("本机缓存：卡片按（课程 + 句子时间范围 + 文本 + 上下文）指纹保存。同一内容再次打开直接读本地缓存，0 Token；想升级时用「用 LLM 重新解析」显式覆盖。")
                        bullet("诚实降级：服务端未配置 LLM（当前健康接口 llm.configured=false）时自动用「内置词库 + 词根 + 同课真实例句」生成三卡并标注「本地模板」，绝不伪造整句中文译文；配置 Key 后自动走大模型。")
                    }
                }

                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("5. 短语本、同句练习历史与成长值", systemImage: "chart.line.uptrend.xyaxis").font(.headline)
                        bullet("短语收藏：跟读卡片上的「意群胶囊」可一键点击收藏（再点取消），也可收藏整句。短语库支持闪卡复习与原声回听。")
                        bullet("复习节奏：新短语当天可复习；「认识」升一档，间隔 1 → 3 → 7 → 15 天，满 5 档毕业；「模糊」降一档当天重练。")
                        bullet("同句录音历史：每次跟读录音独立保留 WAV 文件（不覆盖上一次），评分卡下方列出本句所有历史尝试，可逐条试听与最好成绩对比。")
                        bullet("成长 XP（每日防刷上限）：专注 1 分钟 = 1 XP（每天最多计 30 分钟）+ 当天学习自动打卡 5 XP；练过的去重句子每句 2 XP（每天最多 20 句）；新收藏短语每条 2 XP（每天最多 5 条）。")
                    }
                }

                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("6. 键盘快捷键速查（练习页生效，输入文字时不拦截）", systemImage: "keyboard").font(.headline)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                            keyRow("空格 Space", "主按钮：播放 / 暂停 / 确认步骤 / 结束录音")
                            keyRow("← / →", "上一句 / 下一句")
                            keyRow("R", "重听当前句（或重开 AB 区间）")
                            keyRow("S", "跟读评分：听原声后自动录音（再按结束）")
                            keyRow("C", "英文字幕 开 / 关")
                            keyRow("G", "字幕模式循环：英文 → 词下释义 → 隐藏")
                            keyRow("A", "AB 循环：开启当前句 AB / 退出 AB 循环")
                            keyRow("[ / ]", "以当前播放头位置设 A 点 / B 点")
                            keyRow("L", "七步：遍数设置；自由精听：单句循环开关")
                            keyRow(", / .", "自由精听下播放位置 -3 秒 / +3 秒")
                            keyRow("P", "精讲当前句并切到右侧「精讲」页签")
                            keyRow("Esc", "关闭词卡等弹窗")
                        }
                    }
                }

                Text("工作台布局、词下释义阅读器、AB 时间轴、三卡精讲与成长体系设计参考了开源项目 TideSparrow/shadowing-english（MIT License），在纯 Swift / SwiftUI 下重新实现并适配鹦鹉跟读云端语料与七步引擎。")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            .padding(26)
        }
        .background(Color.clear)
    }

    private func modeIntroCard(title: String, color: Color, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BrandBadge(text: title, color: color, filled: true)
            ForEach(lines, id: \.self) { l in
                Label(l, systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.primary)
                    .labelStyle(PlainLabelStyle())
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11).fill(color.opacity(0.08)))
    }

    private func bullet(_ t: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(Theme.orange).frame(width: 5, height: 5).padding(.top, 6)
            Text(t).font(.callout).foregroundStyle(.primary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func keyRow(_ k: String, _ desc: String) -> some View {
        HStack(spacing: 10) {
            Text(k).font(.system(size: 11, weight: .bold, design: .rounded))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.stroke))
                .frame(width: 96, alignment: .center)
            Text(desc).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct PlainLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .top, spacing: 6) {
            configuration.icon.font(.caption).foregroundStyle(Theme.teal)
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}
