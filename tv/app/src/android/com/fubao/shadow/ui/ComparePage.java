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

/** ComparePage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class ComparePage extends PageBase {
    ComparePage(Ui ui) { super(ui); }

    void draw() {
        Model.Sentence s = ui.curSentence();
        if (s == null) { pageLoading(); return; }
        final ShadowScore.Result sr = ui.lastScore;
        boolean ok = ui.lastRec != null && ui.lastRec.ok;
        header("跟读评分 · 录音对比", "跟读评分 · 录音对比",
                "第 " + (ui.P.s + 1) + " 句 · 本地信号评分（节奏 / 时长 / 停顿 / 音量 / 起音）：不联网、不排名，不是音素级发音评测",
                "录音 " + ui.recCount + " 次");
        // 按钮先注册：foc=2 →「再读一次」（听原声 → 自动开始跟读录音 → 出分）
        float by = 848, bh = 54;
        btnI("replay", "cmpListen", "", "重听原句", "重听原句", 144, by, 250, bh, false, false, "", Node.SCROLL_NONE, 22, 20);
        btnI("play", "cmpPlayRec", "", "播放我的录音", "播放我的录音", 408, by, 260, bh, false, false, "", Node.SCROLL_NONE, 22, 20);
        btnI("mic", "cmpRerecord", "", "再读一次（听原声→自动录音→评分）", "再读一次", 682, by, 300, bh, false, false, "", Node.SCROLL_NONE, 22, 20);
        btnI("check", "cmpDone", "", "完成", ui.P.step == 6 ? "完成 · 看小节小结" : "完成 · 回跟读主屏", 996, by, 300, bh, true, false, "", Node.SCROLL_NONE, 22, 20);
        k.textL("再读一次 = 先重听原句 → 播完自动开始跟读录音 → 按 OK 结束即出分", 1312, by + 32, 15, Theme.MUTED, false);

        // ---------------------------------------------------------------- 左：评分卡
        float lx = 144, ly = 192, lw = 760, lh = 508;
        card(lx, ly, lw, lh, 22);
        k.textL("跟读评分", lx + 30, ly + 34, 16, Theme.TEAL, true);
        String tag = "本地信号评分 · 满分 100";
        float tw = chipW(tag, 28, 14);
        chip(tag, lx + lw - 28 - tw, ly + 18, 28, T_ORG, Theme.ORANGE, 14);
        k.line(lx + 30, ly + 52, lx + lw - 30, ly + 52, Theme.LINE, 1f);

        String[] tipList;
        if (sr == null) {
            k.textL("—", lx + 36, ly + 146, 84, Theme.MUTED, true);
            k.textL("/ 100", lx + 180, ly + 146, 26, Theme.MUTED, false);
            k.textL("还没有评分", lx + 36, ly + 190, 22, Theme.INK2, true);
            tipList = new String[]{"按下方「再读一次」：先听原句原声 → 自动开始跟读录音 → 按 OK 结束即可得到评分。"};
            k.textL("评分在本机用录音能量包络与原句词级时间轴计算", lx + 30, ly + lh - 26, 15, Theme.MUTED, false);
        } else if (!sr.valid) {
            k.textL("0", lx + 36, ly + 146, 84, Theme.RED, true);
            k.textL("/ 100", lx + 106, ly + 146, 26, Theme.MUTED, false);
            float gw = chipW("未检测到人声", 34, 16);
            chip("未检测到人声", lx + 210, ly + 104, 34, T_RED, Theme.RED, 16);
            k.textL("评分无效 · 需要重录", lx + 36, ly + 190, 22, Theme.INK2, true);
            k.wrap("麦克风没有采集到足够的人声（有效帧不足或平均音量过低），因此不打分。请确认电视 / 遥控器麦克风可用并靠近朗读；若设备无可用麦克风，可先用「重听原句」练节奏。",
                    lx + 30, ly + 228, lw - 60, 17, Theme.INK2, false, 1.45f, 5);
            k.textL("录音属性：时长 " + String.format(Locale.US, "%.1f", sr.recDurMs / 1000.0) + " 秒 · 平均 " + Math.round(ui.lastRec.avgDb) + " dB · 峰值 " + Math.round(ui.lastRec.peakDb) + " dB",
                    lx + 30, ly + lh - 26, 15, Theme.MUTED, false);
            tipList = sr.tips;
        } else {
            float totalW = k.textW(String.valueOf(sr.total), 84, true);
            k.textL(String.valueOf(sr.total), lx + 36, ly + 146, 84, sr.total >= 80 ? Theme.ORANGE : sr.total >= 65 ? Theme.INK : Theme.RED, true);
            k.textL("/ 100", lx + 36 + totalW + 10, ly + 146, 26, Theme.MUTED, false);
            float gw = chipW(sr.grade, 34, 16);
            int gbg = sr.total >= 80 ? T_ORG : sr.total >= 65 ? T_BG : T_RED;
            int gfg = sr.total >= 80 ? Theme.ORANGE : sr.total >= 65 ? Theme.TEAL : Theme.RED;
            chip(sr.grade, lx + 36 + totalW + 100, ly + 104, 34, gbg, gfg, 16);
            k.textL("总分 = 节奏 30 + 完整 20 + 流利 20 + 音量 15 + 起音 15", lx + 36, ly + 182, 15, Theme.MUTED, false);
            String[][] rows = {
                    {"节奏同步", "与原句词级节奏包络的相关度", String.valueOf(sr.rhythm), String.valueOf(ShadowScore.MAX_RHYTHM)},
                    {"时长完整", "录音 / 原句时长贴近度 + 有效发声占比", String.valueOf(sr.complete), String.valueOf(ShadowScore.MAX_COMPLETE)},
                    {"流利停顿", "发声段内的停顿占比（越少越好）", String.valueOf(sr.fluency), String.valueOf(ShadowScore.MAX_FLUENCY)},
                    {"音量清晰", "平均音量与峰值音量", String.valueOf(sr.volume), String.valueOf(ShadowScore.MAX_VOLUME)},
                    {"起音响应", "开口延迟（约 0.3–0.6 秒最佳）", String.valueOf(sr.onset), String.valueOf(ShadowScore.MAX_ONSET)}
            };
            for (int i = 0; i < rows.length; i++) {
                float ry = ly + 208 + i * 53;
                k.textL(rows[i][0], lx + 34, ry, 17, Theme.INK, true);
                k.textEll(rows[i][1], lx + 130, ry, 14, Theme.MUTED, false, 380);
                k.textR(rows[i][2] + " / " + rows[i][3], lx + lw - 32, ry, 17, Theme.ORANGE, true);
                int mx = Integer.parseInt(rows[i][3]);
                k.bar(lx + 34, ry + 10, lw - 68, 7, Math.min(1f, Integer.parseInt(rows[i][2]) / (float) Math.max(1, mx)),
                        Integer.parseInt(rows[i][2]) >= mx * 0.7f ? Theme.TEAL : Theme.ORANGE, Theme.CARD2);
            }
            k.textL("50ms 能量包络 vs 原句时间轴 · 本机计算 · 无 LLM / 无云端上传", lx + 30, ly + lh - 24, 14, Theme.MUTED, false);
            tipList = sr.tips;
        }

        // ---------------------------------------------------------------- 右：原句 vs 我的录音
        float rx = 928, ry0 = 192, rw = 848, rh = 508;
        card(rx, ry0, rw, rh, 22);
        k.textL("原句 vs 我的录音", rx + 28, ry0 + 34, 16, Theme.TEAL, true);
        k.textR(Fmt.fmtSec(s.startMs / 1000) + "–" + Fmt.fmtSec(s.endMs / 1000) + " · "
                + String.format(Locale.US, "%.1f", s.durMs / 1000.0) + " 秒 · " + s.words.length + " 词", rx + rw - 28, ry0 + 34, 15, Theme.MUTED, false);
        k.wrap(s.text, rx + 28, ry0 + 64, rw - 56, 20, Theme.INK, true, 1.38f, 2);
        k.line(rx + 28, ry0 + 138, rx + rw - 28, ry0 + 138, Theme.LINE, 1f);

        float recWpm = ok && ui.lastRec.durMs > 0 ? s.words.length / (ui.lastRec.durMs / 60000f) : 0;
        String[][] m = {
                {"原句时长", String.format(Locale.US, "%.1f 秒", s.durMs / 1000.0)},
                {"原句语速", Math.max(1, Math.round(ui.curSec.wpm)) + " wpm"},
                {"起音延迟", ok ? (ui.lastRec.onsetMs >= 0 ? ui.lastRec.onsetMs + " ms" : "未检测到") : "—"},
                {"我的录音", ok ? String.format(Locale.US, "%.1f 秒", ui.lastRec.durMs / 1000.0) : "—"},
                {"录音语速", ok ? Math.round(recWpm) + " wpm" : "—"},
                {"平均 / 峰值", ok ? Math.round(ui.lastRec.avgDb) + " / " + Math.round(ui.lastRec.peakDb) + " dB" : "—"}
        };
        for (int i = 0; i < m.length; i++) {
            int col = i % 2, row = i / 2;
            float cx = rx + 28 + col * 400, cy = ry0 + 166 + row * 46;
            k.textL(m[i][0], cx, cy, 14, Theme.MUTED, false);
            k.textL(m[i][1], cx + 108, cy, 20, Theme.INK, true);
        }
        // 包络图
        float gx = rx + 28, gy = ry0 + 320, gw = rw - 56, gh = 92;
        k.fillRound(gx, gy, gw, gh, 10, 0xFF14202B);
        if (ok && ui.lastRec.env != null && ui.lastRec.env.length > 0) {
            int bars = Math.min(ui.lastRec.env.length, 160);
            float bw = gw / bars;
            for (int i = 0; i < bars; i++) {
                int v = ui.lastRec.env[(int) ((long) i * ui.lastRec.env.length / bars)];
                float hh = Math.max(2f, Math.min(1f, v / 100f) * (gh - 10));
                k.fillRound(gx + i * bw, gy + gh - 4 - hh, Math.max(1.5f, bw - 1f), hh, 1.5f, v >= ShadowScore.VOICE_LEVEL ? Theme.TEAL : 0xFF3A4A58);
            }
        } else {
            k.textC(ok ? "无包络数据" : "还没有录音：按「再读一次」开始跟读", gx + gw / 2f, gy + gh / 2f, 19, Theme.MUTED, false);
        }
        k.textL("50ms 帧能量包络 0–100（青色 = 发声帧，阈值 " + ShadowScore.VOICE_LEVEL + "）", gx, gy + gh + 22, 14, Theme.MUTED, false);
        String extra = ok ? ("停顿占比 " + Math.round(ui.lastRec.pauseRatio * 100) + "% · 采样源 " + ((ui.micSource == null || ui.micSource.isEmpty()) ? "—" : ui.micSource)
                + " · 预标音变 " + (s.changes != null ? s.changes.length : 0) + " 处") : "还没有可用的录音数据";
        k.textL(extra, gx, ry0 + rh - 22, 14, Theme.MUTED, false);
        if (ui.micErr != null && !ui.micErr.isEmpty()) k.textR("麦克风：" + k.ellipsize(ui.micErr, 14, false, 300), rx + rw - 28, ry0 + rh - 22, 14, Theme.RED, false);

        // ---------------------------------------------------------------- 底部：反馈建议
        float dx = 144, dy = 712, dw = 1632, dh = 122;
        card(dx, dy, dw, dh, 22);
        k.textL("反馈建议", dx + 28, dy + 30, 15, Theme.TEAL, true);
        k.textR("本地规则生成 · 最多 3 条 · 不排名", dx + dw - 28, dy + 30, 14, Theme.MUTED, false);
        if (tipList != null) {
            for (int i = 0; i < tipList.length && i < 3; i++) {
                k.textEll((i + 1) + ". " + tipList[i], dx + 28, dy + 56 + i * 24, 16, Theme.INK2, false, dw - 56);
            }
        }
        hint("‹←→↑↓› 选按钮（默认停在「再读一次」） · ‹OK› 执行 · ‹返回› 跟读主屏");
    }

    private String changesLine(Model.Sentence s) {
        if (s.changes == null || s.changes.length == 0) return "无预标音变";
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < s.changes.length && i < 4; i++) {
            if (i > 0) b.append("；");
            Model.Change c = s.changes[i];
            b.append(c.type).append(' ').append(c.from).append("→").append(c.to);
        }
        if (s.changes.length > 4) b.append(" 等 " + s.changes.length + " 处");
        return b.toString();
    }
}
