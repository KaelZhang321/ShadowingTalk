import SwiftUI
import ShadowCore

struct GuideView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("怎么学 · 两种方法详解").font(.system(size: 32, weight: .bold)).foregroundStyle(Theme.heading)
                    Text("全站同一时刻只围绕一种学习模式展开：当前为「\(app.learningTrack.fullTitle)」。可在首页右上角切换模式，两种方法的理论与步骤完整介绍如下。")
                        .font(.system(size: 17)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                }

                // 一、七步跟读法（独立大字号章节）
                guideChapter(
                    badge: "方法一 · 小段精磨",
                    title: "七步影子跟读法",
                    subtitle: "核心目标：把每一句的发音、语流、节奏磨到像母语者一样准确自然，强调「录音对照 + 高频微纠错」。",
                    color: Theme.brandGreen,
                    isActive: app.learningTrack == .sevenStep
                ) {
                    stepBlock(n: "01", title: "盲听抓大意（字幕关闭）", body: "关掉英文字幕完整听本句，靠耳朵捕捉重音落点、停顿位置与语调起伏。听不懂时不要急着看稿，先让耳朵形成第一印象。")
                    stepBlock(n: "02", title: "小声跟读 · 语音试探（mumbling）", body: "字幕仍保持关闭或极淡提示，跟着原声小声模仿节奏与声形，不纠结个别生词意思，先把口腔肌肉调动起来。")
                    stepBlock(n: "03", title: "同步朗读 · 影子跟读（Shadowing）", body: "落后原声 0.3–0.8 秒同步复述，像影子一样贴着声音走。重点模仿连读、弱读与句重音，而不是逐字念稿。")
                    stepBlock(n: "04", title: "弄懂原文（第 3.5 步插入）", body: "在语流循环中间插入理解与词汇环节：打开英文原文或词下释义，点单词查词根词缀，或用「AI 深解」拆解语法结构、连读弱读与吞音。")
                    stepBlock(n: "05", title: "不看原文跟读 · 脱稿复现", body: "再次收起字幕，把刚理解清楚的表达从短时记忆直接说出来，检验是否真正内化成可脱口而出的语块。")
                    stepBlock(n: "06", title: "单练难点 · 卡壳句攻克", body: "把始终跟不上的句子挑出来反复听、反复跟。配合 AB 循环（快捷键 A 或 [ ]）把连读处锁在 0.5–2 秒区间内密集打磨。")
                    stepBlock(n: "07", title: "录音对比评分 · 五维反馈", body: "先听原声再自动开录，录音后生成节奏、完整度、流畅度、音量、起音时机五维评分与波形叠合对照；若已配置腾讯云口语评测，还会同步给出词/音素级准确度、流利度、完整度与逐词红黄绿标记。")
                    infoPill("字幕原则：七步模式字幕只提供「英文原文 / 词下释义 / 隐藏字幕」，不提供整句中文字幕，避免大脑绕开英文直接读母语。")
                    actionRow(track: .sevenStep, primaryTitle: "切换到七步跟读并去选课")
                }

                // 二、100LS 百遍听说（独立大字号章节）
                guideChapter(
                    badge: "方法二 · 一部百遍",
                    title: "100LS（张同完原书五阶段）",
                    subtitle: "理论来源：张同完《我在100天内自学英文翻转人生》。选一部真正喜欢的英文视频，按严格字幕顺序完成约 100 次听说内化，把一整部片子的语流变成自己的反射。",
                    color: Theme.primaryBlue,
                    isActive: app.learningTrack == .ls100
                ) {
                    stepBlock(n: "第1遍", title: "关掉所有字幕，完整观看/收听", body: "关闭所有字幕一口气看完本节。听不懂也绝不暂停、绝不查词，靠画面、表情与语音语调抓住剧情主线与说话人的情绪。")
                    stepBlock(n: "第2遍", title: "只开「中文字幕」核对意思", body: "原书要求第 2 遍打开中文字幕确认刚才没听懂的情节（本软件在第 2 遍隐藏英文原文，避免眼睛只盯英文而漏掉核对目的）。中文字幕由本机 Ollama 翻译模型离线自动生成，逐句补齐。")
                    stepBlock(n: "第3遍", title: "切换成「英文字幕」，查词与精学", body: "换成英文原文，把那些「看懂了中文意思、却不知道英文怎么说」的词句用荧光笔般点出来：点单词查词义、点「AI 深解」看【语法结构】【连读与弱读】【吞音与未发音词】三大板块，抄下高频表达。")
                    stepBlock(n: "第4步", title: "看英文字幕逐句/片段反复听说", body: "针对第3遍仍听不清、说不顺的片段逐句反复练，直到不结巴、不卡词、完全跟上演员速度。支持每句目标 1/3/5/10/30 遍、自动留白朗读窗（语速 0.6–1.5× 可调）、听与说分开计次。")
                    stepBlock(n: "第5步", title: "关掉所有字幕，复诵剩余 97 遍", body: "再次关掉字幕大声跟读/复诵剩余 97 遍（前 3 遍 + 第4步基础循环，合计约 100 遍听说量），听到上句能自然接下句。支持「自动连播刷遍」，临时核对可点「核对一句」短暂亮英文。")
                    infoPill("字幕原则：100LS 字幕严格与当前遍数绑定——第1遍隐藏、第2遍仅中文、第3遍与第4步英文（可切词下释义）、第5遍隐藏。不能提前偷看英文。")
                    actionRow(track: .ls100, primaryTitle: "切换到 100LS 并去选课")
                }

                // 三、字幕获取与切句精度（本软件地基）
                SurfaceCard(padding: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        Label("字幕怎么来的、句子怎么切的（为什么现在能对齐）", systemImage: "waveform.badge.magnifyingglass")
                            .font(.system(size: 23, weight: .bold)).foregroundStyle(Theme.heading)
                        bigBullet("四级字幕来源优先级：① YouTube 人工 CC 字幕（youtube-transcript-api + json3 词级时间戳，经局部 NW 序列对齐与口播校准）→ ② YouTube 自动字幕 → ③ B站字幕 → ④ 无字幕或字幕与口播对不上时，自动用本机隔离环境 faster-whisper 语音识别（词级时间戳）重建字幕。")
                        bigBullet("绝不把机翻当英文字幕：抓取 YouTube 字幕时严格区分原语言轨道与 tlang 机翻轨道，避免「英文时间轴配机翻文本」的错位。")
                        bigBullet("句尾多词根治：SBD 句法切分 + 动态规划最优分句后，句尾物理边界硬夹到下一句起音前 35ms（next_t − 35ms），叠加局部声能波谷修正，不会把下一句开头的单词带进本句。")
                        bigBullet("自定义链接重校：课程详情页提供「重新获取并重校字幕」与「生成/补全中文字幕」按钮，老链接无需删除重加即可升级。")
                    }
                }

                // 四、AI 深解与大模型配置（Ollama / DeepSeek）
                SurfaceCard(padding: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        Label("AI 深解、大模型（Ollama / DeepSeek）与口语评分", systemImage: "brain.head.profile")
                            .font(.system(size: 23, weight: .bold)).foregroundStyle(Theme.heading)
                        bigBullet("AI 深解三板块：【① 语法结构】句型骨架与修饰关系；【② 连读、弱读与失去爆破】哪里连读成音节、哪些元音弱化成 /ə/、哪些辅音只摆口型不爆破；【③ 吞音与未发音词（字幕有，嘴里轻）】标出 like、of、and、to 等在真实语速里几乎听不见的词与原因。未配大模型时用本机离线音变规则秒出；配置后用 LLM 深度升级。")
                        bigBullet("支持 Ollama 本机模型（默认 http://127.0.0.1:11434/v1，免 API Key，自动列出已拉取模型）与 DeepSeek（https://api.deepseek.com/v1，模型 deepseek-chat / deepseek-reasoner），也可填任何 OpenAI 兼容接口。在「设置」页可测试连接并一键保存。")
                        bigBullet("跟读双评分：本地五维节奏/能量评分（即时、离线）+ 腾讯云口语评测 SOE（词与音素级打分、漏读/错读/多读标记）。SOE 密钥只保存在本机私有配置文件（0600 权限），不上传到任何第三方仓库。")
                    }
                }

                // 五、快捷键
                SurfaceCard(padding: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        Label("键盘快捷键速查（练习页生效，输入文字时不拦截）", systemImage: "keyboard")
                            .font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.heading)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                            keyRow("空格 Space", "主按钮：播放 / 暂停 / 进入下一阶段 / 结束录音")
                            keyRow("← / →", "上一句 / 下一句")
                            keyRow("R", "重听当前句（或重开 AB 区间）")
                            keyRow("S", "跟读录音评分：听原声后自动录音（再按结束）")
                            keyRow("C", "字幕临时开 / 关（受当前 100LS 阶段规则约束）")
                            keyRow("G", "字幕模式循环（按当前学习阶段给可用项）")
                            keyRow("A", "AB 区间循环开关（不改变学习模式）")
                            keyRow("[ / ]", "以当前播放头位置设 A 点 / B 点")
                            keyRow("L", "七步：遍数配方；100LS：单句/盲跟目标遍数")
                            keyRow(", / .", "区间播放中位置 -3 秒 / +3 秒")
                            keyRow("P", "三卡精讲当前句并切到右侧「精讲」页签")
                            keyRow("Esc", "关闭词卡等弹窗")
                        }
                    }
                }
            }
            .padding(30)
        }
        .background(Color.clear)
    }

    @ViewBuilder
    private func guideChapter<Content: View>(badge: String, title: String, subtitle: String, color: Color, isActive: Bool, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                Text(badge).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(color))
                Text(title).font(.system(size: 26, weight: .heavy)).foregroundStyle(Theme.heading)
                Spacer()
                if isActive {
                    BrandBadge(text: "当前学习模式", color: color, filled: false)
                }
            }
            Text(subtitle).font(.system(size: 17)).foregroundStyle(Theme.textSecondary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            Divider()
            content()
        }
        .padding(26)
        .background(RoundedRectangle(cornerRadius: 20).fill(Color.white))
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(isActive ? color.opacity(0.75) : Theme.stroke, lineWidth: isActive ? 2 : 1)
        )
        .shadow(color: Color.black.opacity(0.035), radius: 10, x: 0, y: 3)
    }

    private func stepBlock(n: String, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text(n).font(.system(size: 15, weight: .heavy, design: .rounded)).foregroundStyle(Theme.brandGreenDark)
                .frame(width: 64, height: 38).background(RoundedRectangle(cornerRadius: 10).fill(Theme.greenTint))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.heading)
                Text(body).font(.system(size: 16)).foregroundStyle(Color(hex: 0x3A4A46)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.surface2))
    }

    private func infoPill(_ t: String) -> some View {
        Label(t, systemImage: "checkmark.shield.fill")
            .font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.brandGreenDark)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.greenTint.opacity(0.65)))
    }

    private func actionRow(track: LearningTrack, primaryTitle: String) -> some View {
        HStack(spacing: 12) {
            if app.learningTrack != track {
                Button(primaryTitle) {
                    app.setLearningTrack(track)
                    app.detailCourse = nil
                    app.selection = .shelf
                }.toyPrimary(Theme.brandGreen, fontSize: 15)
            } else {
                Button("以当前模式去选课") {
                    app.detailCourse = nil
                    app.selection = .shelf
                }.toyPrimary(Theme.brandGreen, fontSize: 15)
            }
        }
        .padding(.top, 4)
    }

    private func bigBullet(_ t: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(Theme.brandGreen).frame(width: 7, height: 7).padding(.top, 8)
            Text(t).font(.system(size: 16)).foregroundStyle(Theme.textPrimary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func keyRow(_ k: String, _ desc: String) -> some View {
        HStack(spacing: 10) {
            Text(k).font(.system(size: 13, weight: .bold, design: .rounded))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.raised))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.stroke))
                .frame(width: 108, alignment: .center)
            Text(desc).font(.system(size: 14)).foregroundStyle(.secondary)
        }
    }
}
