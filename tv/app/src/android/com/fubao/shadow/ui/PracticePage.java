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

/** PracticePage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class PracticePage extends PageBase {
    PracticePage(Ui ui) { super(ui); }

    void draw() {
        Model.Video v = ui.curVideo;
        if (v == null || ui.curSec == null) { pageLoading(); return; }
        Model.Sentence s = ui.curSentence();
        if (s == null) {
            header("跟读主屏", "暂无句子", "本节没有可练习的句子", null);
            hint("‹返回› 上一页");
            return;
        }
        final int step = ui.P.step, n = ui.curSents.length;
        final int need = Math.max(1, ui.P.needLoops(ui.loopCfg));
        final boolean userStep = Steps.USER[step];
        final boolean rec = ui.P.recording;

        // 顶部（与其它页一致的橙色竖条 + 眉题 + 大标题）
        k.fillRound(L, 86, 6, 66, 3, Theme.ORANGE);
        k.textEll("跟读主屏 · 第 " + ui.P.stepNo() + " / " + ui.P.stepTotal() + " 步" + (ui.P.quick ? " · 快练 3 步" : " · 七步法")
                + " · 小节 " + (ui.secIdx + 1) + "/" + v.sections.length
                + " · " + ui.curSec.startLabel + "–" + ui.curSec.endLabel, L + 20, 97, 16, Theme.TEAL, true, 1000);
        String stepTitle = ui.stepLabel(step);
        String stT = k.ellipsize(stepTitle, 38, true, 620);
        k.textL(stT, L + 20, 132, 38, Theme.INK, true);
        float sw = k.textW(stT, 38, true);
        k.textEll(Steps.HINT[step], L + 20 + sw + 18, 137, 18, Theme.INK2, false, 860);
        k.textR("第 " + (ui.P.s + 1) + " / " + n + " 句 · " + Math.max(1, Math.round(ui.curSec.wpm)) + " wpm · " + ui.curSec.difficulty, R, 136, 18, Theme.INK2, true);
        k.line(L, 172, R, 172, Theme.LINE, 1.2f);

        // 进度条：七步法 7 段 / 快练 3 段（已完成为青绿、当前橙底深字、未到为深色描边）
        float sx = L, sy = 190, stripW = 1262, sh = 32;
        final int totalSteps = ui.P.stepTotal();
        final int curStepIdx = ui.P.stepNo() - 1;
        float segW = stripW / (float) totalSteps;
        for (int i = 0; i < totalSteps; i++) {
            float x = sx + i * segW;
            boolean curS = i == curStepIdx, doneS = i < curStepIdx;
            int bgC = curS ? Theme.ORANGE : doneS ? 0xFF1B4340 : 0xFF16222E;
            int fgC = curS ? Theme.DARK_INK : doneS ? Theme.TEAL : Theme.MUTED;
            if (curS) k.fillRound(x - 2, sy - 2, segW + 2, sh + 4, 12, 0x33FF8B4B);
            k.fillRound(x, sy, segW - 6, sh, 10, bgC);
            if (!curS && !doneS) k.strokeRound(x, sy, segW - 6, sh, 10, Theme.LINE, 1f);
            String nm = ui.P.quick ? ((i + 1) + " " + Steps.QUICK_NAMES[i])
                    : ((i + 1) + " " + (Steps.BASE[i] != null ? Steps.BASE[i] : Steps.USER_NAME[i]));
            k.textC(k.ellipsize(nm, 15, curS, segW - 16), x + (segW - 6) / 2f, sy + sh / 2f, 15, fgC, curS);
        }
        // 顶部右侧提示：普通模式显示每句遍数；快练模式显示 3 步流程
        k.textR(ui.P.quick ? "快练：盲听 → 同步朗读 → 录音对比 · 更多里切回七步法"
                : "每句 " + ui.loopCfg.total() + " 遍 · 复读次数在「更多」里调", R, 212, 15.5f, Theme.MUTED, false);

        // 舞台卡
        float cx0 = 144, cy0 = 236, cw0 = 1632, ch0 = 330;
        k.shadowDown(cx0, cy0, cw0, ch0, 24);
        k.gradRound(cx0, cy0, cw0, ch0, 24, 0xFF1A2B3B, 0xFF121D28, true);
        k.strokeRound(cx0, cy0, cw0, ch0, 24, Theme.LINE, 1.2f);
        k.strokeRound(cx0 + 1.5f, cy0 + 1.5f, cw0 - 3, ch0 - 3, 22.5f, 0x12FFFFFF, 1f);
        float ix = cx0 + 32, iw = cw0 - 64;
        float chx = ix;
        chx += chip("第 " + (ui.P.s + 1) + " / " + n + " 句", chx, cy0 + 22, 30, T_ORG, Theme.ORANGE, 15) + 10;
        chx += chip(Fmt.fmtSec(s.startMs / 1000) + "–" + Fmt.fmtSec(s.endMs / 1000) + " · "
                + String.format(Locale.US, "%.1f", s.durMs / 1000.0) + " 秒 · " + s.words.length + " 词", chx, cy0 + 22, 30, T_MUT, Theme.INK2, 15) + 10;
        if (s.changes != null && s.changes.length > 0) chip("音变 " + s.changes.length, chx, cy0 + 22, 30, T_AMB, Theme.AMBER, 15);

        String status = null; int statusCol = Theme.MUTED, statusBg = T_MUT;
        if (rec) {
            boolean isShadow = "shadow".equals(ui.recPurpose);
            status = (isShadow ? "● 跟读中 " : "● 录音中 ") + String.format(Locale.US, "%.1f", ui.recorder.elapsedMs() / 1000.0) + " / 30 秒 · OK 结束并评分";
            statusCol = Theme.RED; statusBg = T_RED;
        } else if (ui.shadowPending) {
            status = "♪ 正在听原声 · 播完自动开始跟读录音";
            statusCol = Theme.AMBER; statusBg = T_AMB;
        } else if (ui.wordMode) {
            status = "选词模式 · ←→ 选词 · OK 查词 · 返回退出";
            statusCol = Theme.ORANGE; statusBg = T_ORG;
        } else if (ui.streamAudioUnavailable || !v.audioPlayable) {
            status = "无音频源 · 仅字幕练习";
            statusCol = Theme.AMBER; statusBg = T_AMB;
        } else if (ui.streamFailed) {
            status = "音频流失败 · 主按钮可重试";
            statusCol = Theme.RED; statusBg = T_RED;
        } else if (ui.streamPreparing) {
            status = "正在在线取流…";
            statusCol = Theme.AMBER; statusBg = T_AMB;
        } else if (ui.P.paused) {
            status = "已暂停";
            statusCol = Theme.AMBER; statusBg = T_AMB;
        }
        if (status != null) {
            float sw3 = k.textW(status, 15, true) + 27;
            float ssx = cx0 + cw0 - 32 - sw3;
            k.fillRound(ssx, cy0 + 22, sw3, 30, 15, statusBg);
            k.textC(status, ssx + sw3 / 2f, cy0 + 37, 15, statusCol, true);
        }

        if (rec) {
            float fs = fitWordSize(s, iw, 92);
            drawSentenceWords(s, ix, cy0 + 62, iw, 92, fs, false, false, 0);
            drawRecWave(960, cy0 + 248, 720, 42);
        } else if (ui.wordMode || ui.P.cc) {
            float size = fitWordSize(s, iw - 44, 178);
            boolean highlight = ui.P.playing && !ui.P.paused && ui.streamReady;
            drawSentenceWords(s, ix, cy0 + 66, iw, 182, size, ui.wordMode, highlight, ui.P.elapsedMs);
        } else {
            k.textC("字幕已关闭 · 只听节奏与语调", 960, cy0 + 140, 32, Theme.MUTED, false);
            k.textC("第 " + ui.P.stepNo() + " 步「" + stepTitle + "」· " + (ui.P.quick ? "每句 1 遍" : "每句 " + need + " 遍"), 960, cy0 + 190, 21, Theme.INK2, false);
        }

        double durMs = Math.max(1, s.durMs);
        double el = Math.max(0, Math.min(durMs, ui.P.elapsedMs));
        float barW = iw - 220;
        k.bar(ix, cy0 + ch0 - 32, barW, 8, (float) (el / durMs), rec ? Theme.TEAL : Theme.ORANGE, Theme.CARD2);
        String passTxt = userStep ? "确认步" : ("第 " + Math.min(need, ui.P.repeat + 1) + " / " + need + " 遍");
        k.textR(Fmt.fmtSec((int) (el / 1000)) + " / " + Fmt.fmtSec((int) (durMs / 1000)) + " · " + passTxt,
                cx0 + cw0 - 24, cy0 + ch0 - 28, 17, Theme.MUTED, false);

        // 常用胶囊只保留 4 个：重听 · 主操作 · 跟读评分 · 更多（字幕 / 语速 / 选词 / AI 讲整句 / 复读次数 / 语音助手进二级菜单）
        final float gap = 14, rad = 29, bh = 58;
        final float wReplay = 176, wPrimary = 228, wShadow = 216, wMore = 176;
        final float totalW = wReplay + wPrimary + wShadow + wMore + gap * 3;
        float bx = (1920 - totalW) / 2f, by = 582;
        String primText, primLabel;
        if (userStep) {
            primLabel = step == 3 ? "进入难点屏" : step == 5 ? "进入单练" : (rec ? "结束录音" : "开始录音");
            primText = step == 3 ? "进入难点屏" : step == 5 ? "进入单练" : (rec ? "结束录音" : "开始录音");
        } else {
            primText = ui.P.playing && !ui.P.paused ? "暂停" : (ui.P.paused ? "继续" : "播放");
            primLabel = primText;
        }
        btnI("replay", "replay", "", "重听当前句", "重听", bx, by, wReplay, bh, false, false, "pill", Node.SCROLL_NONE, rad, 20); bx += wReplay + gap;
        String primIcon;
        if (userStep) primIcon = (step == 3 || step == 5) ? "arrowRight" : (rec ? "stop" : "mic");
        else primIcon = (ui.P.playing && !ui.P.paused) ? "pause" : "play";
        btnI(primIcon, "primary", "", primLabel, primText, bx, by, wPrimary, bh, true, false, "pill", Node.SCROLL_NONE, rad, 21); bx += wPrimary + gap;
        String shTxt = rec ? "结束并评分" : (ui.shadowPending ? "准备跟读" : "跟读评分");
        String shIcon = rec ? "stop" : (ui.shadowPending ? "headphones" : "mic");
        btnI(shIcon, "shadow", "", rec ? "结束跟读并评分" : "跟读评分", shTxt, bx, by, wShadow, bh, false, rec || ui.shadowPending, "pill", Node.SCROLL_NONE, rad, 20); bx += wShadow + gap;
        btnI("menudots", "menuOpen", "", "更多功能", "更多", bx, by, wMore, bh, false, false, "pill", Node.SCROLL_NONE, rad, 20);

        // 句子队列卡
        float qx = 144, qy = 660, qw = 1112, qh = 256;
        card(qx, qy, qw, qh, 22);
        k.textL("句子队列", qx + 28, qy + 30, 16, Theme.MUTED, true);
        btnI("chevronLeft", "prev", "", "上一句", "上一句", qx + qw - 262, qy + 14, 112, 34, false, false, "", Node.SCROLL_NONE, 17, 15);
        btnI("chevronRight", "next", "", "下一句", "下一句", qx + qw - 140, qy + 14, 112, 34, false, false, "", Node.SCROLL_NONE, 17, 15);
        // 可见的「选词查词」入口放在句子队列标题旁；节点排在原 6 个节点之后，保持原胶囊/切句索引不变
        btnI("search", "enterWord", "", ui.wordMode ? "退出选词模式" : "选词查词", ui.wordMode ? "退出选词" : "选词查词",
                qx + 160, qy + 14, 168, 34, ui.wordMode, ui.wordMode, "", Node.SCROLL_NONE, 17, 15);
        String prevT = ui.P.s > 0 ? "‹ " + ui.curSents[ui.P.s - 1].text : "‹ （已是本节第 1 句）";
        k.textEll(prevT, qx + 28, qy + 80, 19, ui.P.s > 0 ? Theme.MUTED : Theme.LINE, false, qw - 56);
        k.fillRound(qx + 28, qy + 98, 5, 64, 2.5f, Theme.ORANGE);
        k.wrap(s.text, qx + 46, qy + 94, qw - 76, 24, Theme.INK, true, 1.35f, 2);
        String nextT = ui.P.s < n - 1 ? "› " + ui.curSents[ui.P.s + 1].text : "› （已是本节最后一句）";
        k.textEll(nextT, qx + 28, qy + 190, 19, ui.P.s < n - 1 ? Theme.MUTED : Theme.LINE, false, qw - 56);
        k.bar(qx + 28, qy + 226, qw - 56, 6, (ui.P.s + 1) / (float) Math.max(1, n), Theme.TEAL, Theme.CARD2);

        // 本步要点卡
        float rx = 1272, ry = 660, rw = 504, rh = 256;
        card(rx, ry, rw, rh, 22);
        k.textL("本步要点", rx + 26, ry + 30, 16, Theme.MUTED, true);
        k.textR("不评分 · 不排名", rx + rw - 26, ry + 30, 14, Theme.MUTED, false);
        k.wrap(Steps.HINT[step], rx + 26, ry + 50, rw - 52, 18, Theme.INK, false, 1.35f, 3);
        k.line(rx + 26, ry + 126, rx + rw - 26, ry + 126, Theme.LINE, 1f);
        if (userStep) {
            k.textL("确认步骤 · 不自动播放", rx + 26, ry + 150, 19, Theme.TEAL, true);
            String ul = step == 3 ? "按 OK → 难点屏（挑出难读的音变点）" : step == 5 ? "按 OK → 难点屏单练标记句" : "按 OK /「跟读评分」→ 听原声后录音，读完按 OK 出分";
            k.textEll(ul, rx + 26, ry + 180, 16, Theme.INK2, false, rw - 52);
            k.bar(rx + 26, ry + 200, rw - 52, 6, rec ? Math.min(1f, ui.recorder.elapsedMs() / 30000f) : 0f, Theme.TEAL, Theme.CARD2);
            String rl = rec ? "跟读中 · " + String.format(Locale.US, "%.1f", ui.recorder.elapsedMs() / 1000.0) + " 秒 / 30 秒（上限自动结束）"
                    : "录音只在本机算分与对比，不上传、不保存到服务端";
            k.textEll(rl, rx + 26, ry + 228, 15, Theme.MUTED, false, rw - 52);
        } else {
            k.textL("第 " + Math.min(need, ui.P.repeat + 1) + " / " + need + " 遍 · 自动连播", rx + 26, ry + 150, 19, Theme.TEAL, true);
            k.bar(rx + 26, ry + 170, rw - 52, 6, ui.P.repeat / (float) need, Theme.ORANGE, Theme.CARD2);
            String chg;
            if (s.changes != null && s.changes.length > 0) {
                Model.Change c0 = s.changes[0];
                chg = "音变：" + c0.type + " " + c0.from + " → " + c0.to + (s.changes.length > 1 ? " 等 " + s.changes.length + " 处" : "");
            } else chg = "本句无预标音变 · 按意群平稳读出";
            k.textEll(chg, rx + 26, ry + 202, 16, Theme.AMBER, false, rw - 52);
            k.textL("语速 " + String.format(Locale.US, "%.1f", ui.P.speed) + "x · " + Math.max(1, Math.round(ui.curSec.wpm)) + " wpm", rx + 26, ry + 230, 15, Theme.MUTED, false);
        }
        if (ui.showAudioBanner()) {
            // 无音频源 / 取流失败时覆盖右下「本步要点」卡为提示卡；追加在原 6 个节点之后，保持 na[:6] 不变
            k.fillRound(rx, ry, rw, rh, 22, 0xFF18232F);
            k.strokeRound(rx, ry, rw, rh, 22, Theme.AMBER, 1.6f);
            k.textL(v.audioPlayable ? "音频流加载失败" : "本课程暂无音频源", rx + 26, ry + 34, 20, Theme.AMBER, true);
            float aw = chipW("仅字幕练习", 26, 13) ;
            chip("仅字幕练习", rx + rw - 26 - aw, ry + 14, 26, T_AMB, Theme.AMBER, 13);
            k.wrap(ui.audioNoticeText(), rx + 26, ry + 48, rw - 52, 15.5f, Theme.INK2, false, 1.32f, 2);
            btnI("headphones", "switchPlayable", "", "换一门可播放课程", "换一门可播放课程",
                    rx + 26, ry + 136, rw - 52, 50, true, false, "", Node.SCROLL_NONE, 16, 19);
            btn("retryAudio", "", "重试当前课程音频", "重试当前课程音频",
                    rx + 26, ry + 194, rw - 52, 46, false, false, "", Node.SCROLL_NONE, 16, 17);
        }
        hint("‹←→› 选胶囊 · ‹↑↓› 换区域 · ‹OK› 确认 · 字幕/语速/AI 点「更多」· ‹返回› 回来源页");
    }

    private float countWordLines(Model.Sentence s, float size, float areaW) {
        float space = k.textW(" ", size, false) * 0.9f;
        int lines = 1; float cw = 0;
        for (Model.Word w : s.words) {
            float ww = k.textW(w.w, size, false);
            if (cw > 0 && cw + space + ww > areaW) { lines++; cw = 0; }
            if (cw > 0) cw += space;
            cw += ww;
        }
        return lines;
    }

    private float fitWordSize(Model.Sentence s, float areaW, float areaH) {
        if (s.words == null || s.words.length == 0) return 30f;
        float[] cand = {56, 50, 45, 40, 36, 32, 28};
        for (float sz : cand) {
            if (countWordLines(s, sz, areaW) * sz * 1.38f <= areaH) return sz;
        }
        return 28f;
    }

    private void drawSentenceWords(Model.Sentence s, float areaX, float areaY, float areaW, float areaH, float size,
                                   boolean wordCursor, boolean highlight, double elapsed) {
        if (s.words == null || s.words.length == 0) {
            k.textC(k.ellipsize(s.text, 30, false, areaW), 960, areaY + areaH / 2f, 30, Theme.INK, false);
            return;
        }
        float space = k.textW(" ", size, false) * 0.9f;
        List<List<Integer>> lines = new ArrayList<List<Integer>>();
        List<Float> widths = new ArrayList<Float>();
        List<Integer> cur = new ArrayList<Integer>();
        float cw = 0;
        for (int i = 0; i < s.words.length; i++) {
            float ww = k.textW(s.words[i].w, size, false);
            if (!cur.isEmpty() && cw + space + ww > areaW) {
                lines.add(cur); widths.add(cw); cur = new ArrayList<Integer>(); cw = 0;
            }
            if (!cur.isEmpty()) cw += space;
            cw += ww; cur.add(i);
        }
        if (!cur.isEmpty()) { lines.add(cur); widths.add(cw); }
        int spoken = highlight ? s.wordIndexAt(elapsed) : -1;
        float lineH = size * 1.38f;
        float totalH = lines.size() * lineH;
        float startY = areaY + (areaH - totalH) / 2f;
        for (int li = 0; li < lines.size(); li++) {
            List<Integer> ln = lines.get(li);
            float x = areaX + (areaW - widths.get(li)) / 2f;
            float cy = startY + li * lineH + lineH / 2f;
            for (int j = 0; j < ln.size(); j++) {
                int wi = ln.get(j);
                String w = s.words[wi].w;
                float ww = k.textW(w, size, false);
                boolean c = wordCursor && wi == ui.wIdx;
                if (c) {
                    k.fillRound(x - 9, cy - lineH * 0.44f, ww + 18, lineH * 0.88f, 10, Theme.ORANGE);
                    k.textL(w, x, cy, size, Theme.DARK_INK, true);
                } else {
                    int col = wi == spoken ? Theme.ORANGE : (wordCursor ? Theme.INK2 : Theme.INK);
                    k.textL(w, x, cy, size, col, false);
                }
                x += ww + space;
            }
        }
    }

    private void drawRecWave(float cx, float baseY, float totalW, float maxH) {
        int bars = recBars.length;
        float gap = 3f;
        float bw = (totalW - gap * (bars - 1)) / bars;
        float x0 = cx - totalW / 2f;
        for (int i = 0; i < bars; i++) {
            int v = recBars[i];
            float h = Math.max(4f, Math.min(1f, v / 100f) * maxH);
            float x = x0 + i * (bw + gap);
            k.fillRound(x, baseY - h, bw, h, Math.min(bw / 2f, 4f), i >= bars - 14 ? Theme.ORANGE : Theme.TEAL);
        }
    }
}
