package com.fubao.shadow.ui;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.text.StaticLayout;
import com.fubao.shadow.core.AiTemplates;
import com.fubao.shadow.core.Deck;
import com.fubao.shadow.core.Fmt;
import com.fubao.shadow.core.Model;
import com.fubao.shadow.core.Progress;
import com.fubao.shadow.core.ReviewQueue;
import com.fubao.shadow.core.Shelf;
import com.fubao.shadow.core.ShadowScore;
import com.fubao.shadow.core.Steps;
import com.fubao.shadow.core.VoiceCommands;
import com.fubao.shadow.core.WordResolver;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/** SettingsPage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class SettingsPage extends PageBase {
    SettingsPage(Ui ui) { super(ui); }

    void draw() {
        Model.Corpus c = ui.corpus;
        header("设置与诊断", "设置与诊断", "在线服务地址 · LLM 代理状态 · 播放 / 录音 / 渲染耗时与错误计数", "Parrot Shadowing TV " + Ui.VERSION + " · " + ui.corpus.videos.size() + " 视频");

        // 左卡：在线数据服务 + 数据流
        float lx = 144, ly = 190, lw = 800, lh = 740;
        card(lx, ly, lw, lh, 22);
        String srcLabel = "lan".equals(ui.api.baseSource()) ? "局域网发现"
                : "manual".equals(ui.api.baseSource()) ? "手动配置" : "内置云端默认";
        k.textL("在线数据服务 · " + srcLabel, lx + 30, ly + 34, 17, Theme.TEAL, true);
        k.textEll(ui.api.base(), lx + 30, ly + 78, 26, Theme.INK, true, lw - 60);
        k.fillCircle(lx + 36, ly + 114, 5, Theme.TEAL);
        k.textL("连接正常 · 目录接口 /api/catalog 已就绪 · 客户端不保存任何媒体 / 字幕文件", lx + 50, ly + 114, 16, Theme.TEAL, true);
        k.line(lx + 30, ly + 136, lx + lw - 30, ly + 136, Theme.LINE, 1f);
        String llmSummary = ui.llmConfigured
                ? ("已配置 · " + (ui.llmModel.isEmpty() ? "模型未声明" : ui.llmModel) + " @ " + (ui.llmHost.isEmpty() ? "—" : ui.llmHost))
                : "未配置（客户端自动回退本地模板）";
        String[][] rows = {
                {"语料规模", c.videos.size() + " 个视频 · " + Shelf.topics(c).size() + " 个主题 · " + c.totalSentences + " 句 · " + Fmt.minutesLabel(c.totalDurationSec)},
                {"目录获取", ui.corpusMs >= 0 ? ui.corpusMs + " ms（GET /api/catalog）" : "—"},
                {"单视频获取", ui.videoFetchMs >= 0 ? ui.videoFetchMs + " ms（GET /api/video/<id>）" : "尚未请求"},
                {"词库装载", ui.deckMs + " ms（assets/anki_deck.json · " + ui.deck.entries + " 词条）"},
                {"跟读评分", "本地信号模型 · 节奏/完整/流利/音量/起音 · 最近 " + (ui.lastScore == null ? "—" : ui.lastScore.total + " 分")},
                {"语音指令", "电视 SpeechRecognizer 听写 · 调用 " + ui.voiceTries + " 次 / 成功 " + ui.voiceOks + " 次"},
                {"AI 解析（LLM）", llmSummary},
                {"使用者档位", "「" + ui.levelName() + "」· 语料册隐藏 " + ui.shelfHiddenCount() + " 个" + (ui.shelfShowAll ? " · 已选显示全部" : "")},
                {"字幕与音频", "不落地本地文件；服务端实时解析哔哩哔哩 / YouTube 音频直链"}
        };
        float ry = ly + 160;
        for (String[] r : rows) {
            k.textL(r[0], lx + 30, ry, 15, Theme.MUTED, false);
            k.textEll(r[1], lx + 150, ry, 15, Theme.INK2, false, lw - 180);
            ry += 34;
        }
        k.line(lx + 30, ry - 6, lx + lw - 30, ry - 6, Theme.LINE, 1f);
        k.textL("数据流说明", lx + 30, ry + 18, 15, Theme.TEAL, true);
        String flow = "1. 课程目录、字幕与音频都在线获取；音频经哔哩哔哩或云端服务流式播放，不在电视落地影片文件。\n"
                + "2. 跟读评分与语音指令在电视上本地处理；AI 解析经云端服务代理，密钥只保存在服务器。\n"
                + "3. 生词本、学习进度、复习记录与档位保存在本机，换服务地址不会丢失。";
        k.wrap(flow, lx + 30, ry + 34, lw - 60, 13.5f, Theme.MUTED, false, 1.4f, 11);

        // 右上：AI 解析（LLM）
        float rx = 968, ry0 = 190, rw = 808, rllmH = 258;
        card(rx, ry0, rw, rllmH, 22);
        k.textL("AI 解析（LLM）", rx + 30, ry0 + 30, 17, Theme.TEAL, true);
        k.fillCircle(rx + 36, ry0 + 64, 5, ui.llmConfigured ? Theme.TEAL : Theme.AMBER);
        String llmStat = ui.llmConfigured
                ? ("已配置 · 模型 " + (ui.llmModel.isEmpty() ? "—" : ui.llmModel))
                : "未配置 · 客户端自动回退本地模板";
        k.textL(llmStat, rx + 50, ry0 + 64, 18, ui.llmConfigured ? Theme.TEAL : Theme.AMBER, true);
        k.textR("服务端 " + (ui.llmVersion.isEmpty() ? "—" : "v" + ui.llmVersion), rx + rw - 28, ry0 + 64, 15, Theme.MUTED, false);
        String up = "上游 " + (ui.llmHost.isEmpty() ? "—" : ui.llmHost) + " · 代理接口 POST /api/ai" + (ui.llmNote.isEmpty() ? "" : " · " + ui.llmNote);
        k.textEll(up, rx + 30, ry0 + 90, 15, Theme.INK2, false, rw - 60);
        k.wrap("Key 只在服务端通过环境变量 LLM_BASE_URL / LLM_API_KEY / LLM_MODEL（或启动参数）配置，不下发给客户端、不写日志；未配置或调用失败时自动回退本地模板，并在解析浮层标注来源。",
                rx + 30, ry0 + 114, rw - 60, 14, Theme.MUTED, false, 1.38f, 2);
        String testTxt = ui.llmBusy ? "正在测试…"
                : ui.llmTestMs >= 0 ? ("最近测试耗时 " + ui.llmTestMs + " ms")
                : "尚未在本次会话测试";
        k.textEll(testTxt, rx + 356, ry0 + 192, 15, ui.llmBusy ? Theme.AMBER : Theme.MUTED, false, rw - 390);
        String noteLine = (ui.llmErr != null && !ui.llmErr.isEmpty())
                ? ("健康检查失败：" + Ui.shortTxt(ui.llmErr, 64))
                : "解析浮层来源标注：「LLM 生成 · model」/「LLM 未配置 · 本地模板输出」· 客户端未配置任何 Key";
        k.textEll(noteLine, rx + 30, ry0 + 230, 14, (ui.llmErr != null && !ui.llmErr.isEmpty()) ? Theme.AMBER : Theme.MUTED, false, rw - 60);

        // 右中：在线播放与录音诊断
        float my = 462, mh = 216;
        card(rx, my, rw, mh, 22);
        k.textL("在线播放与录音", rx + 30, my + 28, 17, Theme.TEAL, true);
        String[][] a = {
                {"取流解析 resolveMs", ui.audioResolveMs >= 0 ? ui.audioResolveMs + " ms" : "—"},
                {"播放器准备 prepareMs", ui.audioPrepareMs >= 0 ? ui.audioPrepareMs + " ms" : "—"},
                {"首帧出声 firstAudioMs", ui.firstAudioMs >= 0 ? ui.firstAudioMs + " ms" : "—"},
                {"取流次数 / 错误", ui.streamReopenCount + " 次 / " + ui.streamErrorCount + " 次"},
                {"最近错误", (ui.lastNetErr == null || ui.lastNetErr.isEmpty()) ? "无" : ui.lastNetErr},
                {"录音次数 / 最近时长", ui.recCount + " 次 / " + (ui.lastRec != null && ui.lastRec.ok ? ui.lastRec.durMs + " ms" : "—")},
                {"麦克风源 / 错误", (ui.micSource == null || ui.micSource.isEmpty() ? "—" : ui.micSource) + " / " + ((ui.micErr == null || ui.micErr.isEmpty()) ? "无" : ui.micErr)},
                {"基线采样", ui.progress.baselines().size() + " 次（每 " + Progress.BASELINE_EVERY_DAYS + " 天）"}
        };
        for (int i = 0; i < a.length; i++) {
            int col = i % 2, row = i / 2;
            float cx = rx + 30 + col * 392, cy = my + 62 + row * 36;
            k.textL(a[i][0], cx, cy - 8, 13, Theme.MUTED, false);
            k.textEll(a[i][1], cx, cy + 10, 16, Theme.INK, true, 360);
        }

        // 右下：渲染与性能
        float my2 = 692, mh2 = 154;
        card(rx, my2, rw, mh2, 22);
        k.textL("渲染与性能", rx + 30, my2 + 26, 17, Theme.TEAL, true);
        k.textR("画布 1920×1080 设计稿 · 7.5% 过扫描安全区", rx + rw - 30, my2 + 26, 14, Theme.MUTED, false);
        String[][] b = {
                {"最近绘制耗时", ui.lastDrawMs + " ms"},
                {"峰值绘制耗时", ui.maxDrawMs + " ms"},
                {"绘制帧数", String.valueOf(ui.drawFrames)},
                {"刷新方式", "按需重绘（播放 / 录音 / 动画时约 30fps）"},
                {"在线目录时间", ui.onlineCatalogAt > 0 ? "已获取" : "—"},
                {"复读次数配置", ui.loopCfg.csv() + " = " + ui.loopCfg.total() + " 遍 / 句"}
        };
        for (int i = 0; i < b.length; i++) {
            int col = i % 2, row = i / 2;
            float cx = rx + 30 + col * 392, cy = my2 + 56 + row * 30;
            k.textL(b[i][0], cx, cy - 7, 12.5f, Theme.MUTED, false);
            k.textEll(b[i][1], cx, cy + 9, 16, Theme.INK, true, 360);
        }

        // 底部与卡片内操作按钮：顺序保持 reload → llmTest → serverSetup；新「服务地址」按钮紧邻 reload 右侧，方向键可达
        btnI("replay", "reload", "", "重新加载在线目录", "重新加载在线目录", 144, 860, 290, 50, true, false, "", Node.SCROLL_NONE, 16, 20);
        btnI("gear", "serverSetup", "", "服务地址与连接", "服务地址与连接", 448, 860, 260, 50, false, false, "", Node.SCROLL_NONE, 16, 20);
        btnI("spark", "llmTest", "", "测试 LLM 连接", ui.llmBusy ? "测试中…" : "测试连接（调用 /api/ai）", rx + 30, ry0 + 166, 300, 46, false, false, "", Node.SCROLL_NONE, 14, 17);
        k.textL("Parrot Shadowing TV · 原生 Android TV 客户端 · " + ui.api.base(), 144, 932, 13, Theme.MUTED, false);
        hint("‹OK› 执行选中操作 · ‹返回› 首页");
    }
}
