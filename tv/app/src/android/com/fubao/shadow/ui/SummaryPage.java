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

/** SummaryPage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class SummaryPage extends PageBase {
    SummaryPage(Ui ui) { super(ui); }

    void draw() {
        Model.Video v = ui.curVideo;
        if (v == null || ui.curSec == null) { pageLoading(); return; }
        header("小节小结", "小节 " + (ui.secIdx + 1) + " 完成",
                Fmt.capFirst(v.title) + " · " + ui.curSec.startLabel + "–" + ui.curSec.endLabel + " · " + ui.curSents.length + " 句",
                "已记入学习记录");

        btnI("next", "summaryNext", "", "下一节", "下一节", 144, 578, 260, 58, true, false, "", Node.SCROLL_NONE, 22, 21);
        btnI("home", "summaryHome", "", "回首页", "回首页", 420, 578, 190, 58, false, false, "", Node.SCROLL_NONE, 22, 21);
        btnI("clock", "reviewOpen", "", "今日复习", "今日复习 " + ui.progress.reviewCount() + " 项（到期 " + ui.reviewDueCount() + "）", 626, 578, 340, 58, false, false, "", Node.SCROLL_NONE, 22, 20);
        k.textL("下一节按「易 / 难交替」自动跳转（已学完跳过）", 986, 607, 15, Theme.MUTED, false);

        // 左：本节重点
        float lx = 144, ly = 190, lw = 980, lh = 360;
        card(lx, ly, lw, lh, 22);
        k.textL("本节重点", lx + 30, ly + 30, 16, Theme.MUTED, true);
        long totalMs = 0;
        LinkedHashMap<String, Integer> counts = new LinkedHashMap<String, Integer>();
        for (Model.Sentence s : ui.curSents) {
            totalMs += s.durMs;
            if (s.changes != null) for (Model.Change c : s.changes) {
                Integer n0 = counts.get(c.type);
                counts.put(c.type, n0 == null ? 1 : n0 + 1);
            }
        }
        String[][] m = {
                {"句子数", String.valueOf(ui.curSents.length)},
                {"总时长", Fmt.fmtMs((int) totalMs)},
                {"平均语速", Math.max(1, Math.round(ui.curSec.wpm)) + " wpm"}
        };
        for (int i = 0; i < 3; i++) {
            float cx = lx + 30 + i * 300;
            k.textL(m[i][0], cx, ly + 72, 15, Theme.MUTED, false);
            k.textL(m[i][1], cx, ly + 112, 36, Theme.INK, true);
        }
        chip(ui.curSec.level + " · " + ui.curSec.difficulty, lx + lw - 30 - chipW(ui.curSec.level + " · " + ui.curSec.difficulty, 30, 15), ly + 26, 30, T_AMB, Theme.AMBER, 15);
        k.line(lx + 30, ly + 150, lx + lw - 30, ly + 150, Theme.LINE, 1f);
        StringBuilder cb = new StringBuilder();
        if (counts.isEmpty()) cb.append("无预标音变");
        else {
            boolean first = true;
            for (Map.Entry<String, Integer> e : counts.entrySet()) {
                if (!first) cb.append(" · ");
                cb.append(e.getKey()).append(" ×").append(e.getValue());
                first = false;
            }
        }
        k.textL("预标音变", lx + 30, ly + 180, 15, Theme.MUTED, true);
        float h1 = k.wrap(cb.toString(), lx + 126, ly + 168, lw - 160, 19, Theme.AMBER, false, 1.42f, 2);
        float cy2 = ly + 180 + h1 + 16;
        k.textL("高频词块", lx + 30, cy2, 15, Theme.MUTED, true);
        List<String> chunks = ui.chunkList();
        String chLine = chunks.isEmpty() ? "本小节暂无高频词块" : Fmt.join(chunks.toArray(new String[chunks.size()]), "  /  ");
        k.wrap(chLine, lx + 126, cy2 - 12, lw - 160, 19, Theme.TEAL, false, 1.42f, 3);

        // 右：学习记录已更新
        float rx = 1148, ry = 190, rw = 628, rh = 360;
        card(rx, ry, rw, rh, 22);
        k.textL("学习记录已更新", rx + 30, ry + 30, 16, Theme.MUTED, true);
        String[][] rows = {
                {"本视频已完成", ui.progress.doneCount(v.id) + " / " + v.sections.length + " 节"},
                {"累计完成小节", ui.progress.totalDoneSections() + " 节"},
                {"今日专注", Math.max(0, ui.progress.focusOn(ui.today()) / 60) + " 分钟"},
                {"连续打卡", ui.progress.streak(ui.todayDays()) + " 天"},
                {"生词本", ui.vocab.size() + " 词 · 待复习 " + ui.vocab.dueCount() + " 词"}
        };
        for (int i = 0; i < rows.length; i++) {
            float cy = ry + 78 + i * 52;
            k.textL(rows[i][0], rx + 30, cy, 17, Theme.MUTED, false);
            k.textR(rows[i][1], rx + rw - 30, cy, 20, Theme.INK, true);
            if (i < rows.length - 1) k.line(rx + 30, cy + 26, rx + rw - 30, cy + 26, Theme.LINE, 1f);
        }
        k.textL("下次打开首页会从上次练到的位置继续", rx + 30, ry + rh - 26, 15, Theme.MUTED, false);

        // 词块加入复习队列
        float qx = 144, qy = 654, qw = 1632, qh = 262;
        card(qx, qy, qw, qh, 22);
        k.textL("加入明日复习队列 · 高频词块", qx + 30, qy + 32, 16, Theme.MUTED, true);
        k.textR("OK 切换 · 已加入 " + ui.progress.reviewCount() + " 项 · 今天到期 " + ui.reviewDueCount() + " 项", qx + qw - 30, qy + 32, 15, Theme.MUTED, false);
        if (chunks.isEmpty()) {
            k.textL("本小节暂无高频词块", qx + 30, qy + 90, 20, Theme.MUTED, false);
        } else {
            float x = qx + 30, y = qy + 66, hh = 54, gap = 12;
            int limit = Math.min(chunks.size(), 7);
            for (int i = 0; i < limit; i++) {
                String c = chunks.get(i);
                String label = c;
                float w = k.textW(label, 20, true) + 64;
                if (x + w > qx + qw - 30 && x > qx + 30) { x = qx + 30; y += hh + gap; }
                int idx = reg("chunk", c, "复习 " + c, "", x, y, w, hh, 27, Node.SCROLL_NONE);
                boolean in = ui.progress.inReview(c);
                k.fillRound(x, y, w, hh, 27, in ? 0x334FD1C5 : Theme.CARD2);
                k.strokeRound(x, y, w, hh, 27, in ? Theme.TEAL : Theme.LINE, in ? 1.8f : 1f);
                k.textC((in ? "✓ " : "+ ") + label, x + w / 2f, y + hh / 2f, 20, in ? Theme.TEAL : Theme.INK2, true);
                focusIf(idx, x, y, w, hh, 27);
                x += w + gap;
            }
            k.textL("次日到期后以「原声带读」出现在『今日复习』（首页进入）；在复习页点「记住了 / 忘了」按 1→3→7→15 天推进，第 4 轮掌握后移出。", qx + 30, qy + qh - 34, 16, Theme.MUTED, false);
        }
        hint("‹←→↑↓› 移动焦点 · ‹OK› 下一节 / 回首页 / 切换词块复习 · ‹返回› 跟读主屏");
    }
}
