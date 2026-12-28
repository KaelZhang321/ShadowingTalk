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

/** HomePage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class HomePage extends PageBase {
    HomePage(Ui ui) { super(ui); }

    void draw() {
        Model.Corpus c = ui.corpus;
        Model.Video v = ui.curVideo;
        if (v == null && !c.videos.isEmpty()) v = c.videos.get(0);
        header("PARROT SHADOWING TV · V" + Ui.VERSION, "鹦鹉跟读 TV",
                "在线语料库（YouTube 字幕 / 哔哩哔哩音频）· " + c.videos.size() + " 个视频 · 人工 CC / 自动字幕 · 七步法", null);

        float hx = 144, hy = 192, hw = 984, hh = 376;
        k.shadowDown(hx, hy, hw, hh, 26);
        k.gradRound(hx, hy, hw, hh, 26, 0xFF1E3042, 0xFF15232F, true);
        k.strokeRound(hx, hy, hw, hh, 26, Theme.LINE, 1.2f);
        k.strokeRound(hx + 1.5f, hy + 1.5f, hw - 3, hh - 3, 24.5f, 0x14FFFFFF, 1f);
        if (v != null) {
            Model.Section sec = ui.curSec;
            String src = "真实语料 · " + v.channel;
            chip(src, hx + 32, hy + 26, 30, T_BG, Theme.TEAL, 15);
            String hmeta = v.wpm + " wpm · " + Fmt.durBucket(v.durationSec);
            float hmw = k.textR(hmeta, hx + hw - 32, hy + 41, 17, Theme.AMBER, true);
            float lvw = chipW(v.level, 26, 14);
            chip(v.level, hx + hw - 32 - hmw - 14 - lvw, hy + 26, 26, 0xCC0A1119, Theme.levelColor(v.level), 14);
            float ty0 = hy + 72;
            float th = k.wrap(Fmt.capFirst(v.title), hx + 32, ty0, hw - 64, 42, Theme.INK, true, 1.16f, 2);
            float my = Math.max(ty0 + th + 26, hy + 196);
            k.textEll(spk(v) + " · 小节 " + (ui.secIdx + 1) + " / " + v.totalSections + " · 句 " + (ui.P.s + 1) + " / " + Math.max(1, ui.curSents.length),
                    hx + 32, my, 21, Theme.INK2, false, hw - 64);
            String stepLine = "上次练到：第 " + ui.P.stepNo() + " / " + ui.P.stepTotal() + " 步「" + ui.stepLabel(ui.P.step) + "」"
                    + (ui.P.quick ? " · 快练 3 步" : "");
            if (sec != null) stepLine += " · 小节 " + sec.startLabel + "–" + sec.endLabel + " · " + sec.difficulty;
            k.textEll(stepLine, hx + 32, my + 34, 18, Theme.MUTED, false, hw - 64);
            int pct = sec != null ? Math.round(((ui.secIdx + (ui.P.s + ui.P.stepNo() / (float) Math.max(1, ui.P.stepTotal())) / Math.max(1, ui.curSents.length)) / Math.max(1, v.totalSections)) * 100f) : 0;
            pct = Math.max(0, Math.min(100, pct));
            k.bar(hx + 32, my + 62, 520, 10, pct / 100f, Theme.ORANGE, Theme.CARD2);
            k.textL("本节进度 " + pct + "%", hx + 32 + 534, my + 67, 16, Theme.MUTED, false);
            float by = hy + hh - 78;
            btnI("play", "resume", "", "继续上次", "继续练这一节", hx + 32, by, 248, 54, true, false, "", Node.SCROLL_NONE, 16, 20);
            btnI("next", "today", "", "开练下一节", "开练下一节", hx + 296, by, 212, 54, false, false, "", Node.SCROLL_NONE, 16, 20);
            btnI("library", "shelf", "", "在线语料册", "在线语料册", hx + 524, by, 196, 54, false, false, "", Node.SCROLL_NONE, 16, 20);
        }

        // 右列：学习进度
        float rx = 1152, rw = 624;
        card(rx, 192, rw, 184, 22);
        k.textL("学习进度", rx + 28, 218, 16, Theme.MUTED, true);
        String[][] st = {
                {String.valueOf(Math.max(0, ui.progress.focusOn(ui.today()) / 60)), "今日专注(分)"},
                {String.valueOf(ui.progress.streak(ui.todayDays())), "连续打卡(天)"},
                {String.valueOf(ui.progress.totalDoneSections()), "完成小节(节)"},
                {String.valueOf(ui.vocab.size()), "生词本(词)"}
        };
        for (int i = 0; i < st.length; i++) {
            float cx = rx + 20 + i * 148 + 70;
            if (i > 0) k.line(rx + 20 + i * 148, 252, rx + 20 + i * 148, 314, Theme.LINE, 1f);
            k.textC(st[i][0], cx, 276, 38, Theme.INK, true);
            k.textC(st[i][1], cx, 324, 15.5f, Theme.MUTED, false);
        }
        int wk = ui.progress.thisWeekDays(ui.todayDays());
        String plan = "8 周计划 · 第 " + ui.progress.planWeek(ui.todayDays()) + " / " + Progress.PLAN_WEEKS + " 周 · 本周打卡 "
                + wk + " / " + Progress.WEEK_TARGET + " 次 · 每日目标 " + Progress.DAY_TARGET_MIN + " 分钟";
        k.textEll(plan, rx + 28, 352, 14, wk >= Progress.WEEK_TARGET ? Theme.TEAL : Theme.ORANGE, true, rw - 56);
        // 右列：在线数据服务
        card(rx, 394, rw, 174, 22);
        k.textL("在线数据服务", rx + 28, 420, 16, Theme.MUTED, true);
        k.textEll(ui.api.base(), rx + 28, 452, 19, Theme.INK2, false, rw - 56);
        k.fillCircle(rx + 34, 486, 5, Theme.TEAL);
        k.textEll("已连接 · " + c.videos.size() + " 个视频（音频可播 " + Shelf.playableCount(c) + "）· " + Fmt.minutesLabel(c.totalDurationSec)
                + " · 目录 " + (ui.corpusMs >= 0 ? ui.corpusMs + " ms" : "—"), rx + 48, 486, 17, Theme.TEAL, false, rw - 82);
        k.textEll("字幕 / 词库 / 音频流全部运行期在线请求，不保存本地文件", rx + 28, 518, 15, Theme.MUTED, false, rw - 56);
        String llmLine = "档位「" + ui.levelName() + "」· AI 解析 " + (ui.llmConfigured ? "LLM 已配置 · " + Ui.shortTxt(ui.llmModel, 20) : "本地模板（LLM 未配置）");
        k.textEll(llmLine, rx + 28, 546, 15, Theme.MUTED, false, rw - 56);

        // 底部快捷卡片：语料册 · 泛听 · 今日复习 · 听力自测定级
        float qy = 592, qh = 232, qw = 393;
        quickCard(0, qy, qw, qh, "shelf", "library", "在线语料册", "可播 " + Shelf.playableCount(c),
                "按来源 / 分级 / 时长 / 主题筛选，左侧「音频」行一键「仅看可播放」；OK 直接开练。", T_BG, Theme.TEAL);
        quickCard(1, qy, qw, qh, "listen", "headphones", "泛听模式", "连续播放",
                "连续播放整节 / 整个视频：只听不跟，只累计专注时间，不计遍数、不评分。", T_VIO, Theme.VIOLET);
        int revN = ui.progress.reviewCount(), revDue = ui.reviewDueCount();
        quickCard(2, qy, qw, qh, "reviewOpen", "clock", "今日复习", revN == 0 ? "空" : (revDue > 0 ? "到期 " + revDue : "待明 " + revN),
                "次日以原声带读出现；「记住了 / 忘了」按 1→3→7→15 天推进，第 4 轮掌握移出。", T_ORG, Theme.ORANGE);
        quickCard(3, qy, qw, qh, "levelTest", "signal", "听力自测定级", ui.levelName(),
                "盲听 3 句自测：泛听档 90%+ / 精练档 70–90% / 暂缓档 <70%，自动调整语料册难度。", T_AMB, Theme.AMBER);

        // 底部 4 个按钮与上方 4 张快捷卡等宽逐列对齐，方向键「↓」从任意卡片直达正下方按钮
        btnI("book", "words", "", "生词本 · 词库", "生词本 · " + ui.vocab.size() + " 词", 144, 842, 393, 52, false, false, "", Node.SCROLL_NONE, 18, 19);
        btnI("chart", "stats", "", "学习记录", "学习记录 · 8 周计划", 557, 842, 393, 52, false, false, "", Node.SCROLL_NONE, 18, 19);
        btnI("mic", "voiceOpen", "", "语音助手", "语音助手（可选）", 970, 842, 393, 52, false, false, "", Node.SCROLL_NONE, 18, 19);
        btnI("gear", "settings", "", "设置与诊断", "设置与诊断 · 服务地址", 1383, 842, 393, 52, false, false, "", Node.SCROLL_NONE, 18, 19);

        hint("‹↑↓←→› 移动焦点 · ‹OK› 确认 · ‹返回› 回上级（首页连按两次退出）");
    }

    private void quickCard(int i, float qy, float qw, float qh, String action, String icon, String title, String tagText, String desc, int tagBg, int tagFg) {
        float qx = 144 + i * (qw + 20);
        int idx = reg(action, "", title, "", qx, qy, qw, qh, 22, Node.SCROLL_NONE);
        k.shadowDown(qx, qy, qw, qh, 22);
        k.gradRound(qx, qy, qw, qh, 22, 0xFF1C2C3C, 0xFF15222F, false);
        k.strokeRound(qx, qy, qw, qh, 22, Theme.LINE, 1.2f);
        k.strokeRound(qx + 1.2f, qy + 1.2f, qw - 2.4f, qh - 2.4f, 20.8f, 0x12FFFFFF, 1f);
        // 图标徽章
        k.fillRound(qx + 24, qy + 22, 46, 46, 14, tagBg);
        k.strokeRound(qx + 24, qy + 22, 46, 46, 14, 0x30FFFFFF, 1f);
        k.icon(icon, qx + 47, qy + 45, 24, tagFg);
        k.textEll(title, qx + 84, qy + 46, 25, Theme.INK, true, qw - 176);
        float tw = chipW(tagText, 28, 14);
        chip(tagText, qx + qw - 22 - tw, qy + 31, 28, tagBg, tagFg, 14);
        k.wrap(desc, qx + 26, qy + 92, qw - 52, 17.5f, Theme.INK2, false, 1.42f, 3);
        k.line(qx + 26, qy + qh - 54, qx + qw - 26, qy + qh - 54, Theme.LINE, 1f);
        k.textL("OK 打开", qx + 26, qy + qh - 27, 17, Theme.ORANGE, true);
        k.icon("arrowRight", qx + qw - 38, qy + qh - 27, 18, Theme.ORANGE);
        focusIf(idx, qx, qy, qw, qh, 22);
    }
}
