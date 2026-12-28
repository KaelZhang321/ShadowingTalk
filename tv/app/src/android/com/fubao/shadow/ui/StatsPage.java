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

/** StatsPage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class StatsPage extends PageBase {
    StatsPage(Ui ui) { super(ui); }

    void draw() {
        header("学习记录", "学习记录",
                "8 周计划：每周 ≥" + Progress.WEEK_TARGET + " 次 · 每次 ≥" + Progress.DAY_TARGET_MIN + " 分钟 · 每 4 周基线对比（语速 wpm / 句中停顿）· 本机保存",
                "今天 " + ui.today());
        int todayM = ui.progress.todayMinutes(ui.todayDays());
        int wk = ui.progress.thisWeekDays(ui.todayDays());
        int planWeek = ui.progress.planWeek(ui.todayDays());
        boolean dayOk = todayM >= Progress.DAY_TARGET_MIN, weekOk = wk >= Progress.WEEK_TARGET;

        // 5 个统计卡
        String[][] st = {
                {String.valueOf(Math.max(0, ui.progress.focusOn(ui.today()) / 60)), "今日专注（分钟）",
                        dayOk ? "已达标（每日 ≥" + Progress.DAY_TARGET_MIN + " 分钟）" : "目标 " + Progress.DAY_TARGET_MIN + " 分钟 · 还差 " + Math.max(0, Progress.DAY_TARGET_MIN - todayM) + " 分钟"},
                {wk + "/" + Progress.WEEK_TARGET, "本周打卡（次）", weekOk ? "本周目标已达成" : "每周 ≥" + Progress.WEEK_TARGET + " 次"},
                {String.valueOf(ui.progress.streak(ui.todayDays())), "连续打卡（天）", "有专注记录即算一天"},
                {String.valueOf(ui.progress.totalDoneSections()), "完成小节（节）", "走到小节小结即记完成"},
                {String.valueOf(ui.vocab.size()), "生词本（词）", "待复习 " + ui.vocab.dueCount() + " 词"}
        };
        int[] accents = {dayOk ? Theme.TEAL : Theme.ORANGE, weekOk ? Theme.TEAL : Theme.ORANGE, Theme.VIOLET, Theme.TEAL, Theme.AMBER};
        for (int i = 0; i < st.length; i++) {
            float x = 144 + i * 328, y = 190, w = 320, h = 132;
            card(x, y, w, h, 20);
            k.fillRound(x + w / 2f - 22, y + 15, 44, 4, 2, accents[i]);
            k.textC(st[i][1], x + w / 2f, y + 37, 15.5f, Theme.INK2, false);
            int valCol = i == 0 ? (dayOk ? Theme.TEAL : Theme.ORANGE) : i == 1 ? (weekOk ? Theme.TEAL : Theme.ORANGE) : Theme.INK;
            k.textC(st[i][0], x + w / 2f, y + 74, 38, valCol, true);
            k.textC(st[i][2], x + w / 2f, y + 111, 13.5f, Theme.MUTED, false);
        }

        // 左：8 周打卡柱状图（最近 8 个自然周，本周在最右）
        float lx = 144, ly = 338, lw = 1000, lh = 286;
        card(lx, ly, lw, lh, 22);
        k.textL("8 周计划 · 每周打卡次数（目标 ≥ " + Progress.WEEK_TARGET + " 次）", lx + 30, ly + 30, 16, Theme.MUTED, true);
        k.textR("第 " + planWeek + " / " + Progress.PLAN_WEEKS + " 周 · 本周 " + wk + " / " + Progress.WEEK_TARGET + " 次 · 累计专注 "
                + Fmt.minutesLabel(ui.progress.totalFocusSec()), lx + lw - 30, ly + 30, 14, weekOk ? Theme.TEAL : Theme.ORANGE, true);
        int[] wDays = ui.progress.weekActiveDays(ui.todayDays());
        float baseY = ly + lh - 42, chartH = 162;
        float goalY = baseY - chartH * Progress.WEEK_TARGET / 7f;
        k.line(lx + 44, goalY, lx + lw - 44, goalY, 0x77FF8247, 1.2f);
        k.textR("目标 ≥" + Progress.WEEK_TARGET + " 次", lx + lw - 44, goalY - 12, 12, Theme.AMBER, true);
        for (int i = 0; i < 8; i++) {
            int d = wDays[i];
            float colX = lx + 69 + i * 114;
            float bh = Math.max(4f, Math.min(1f, d / 7f) * chartH);
            boolean isCurW = i == 7, hit = d >= Progress.WEEK_TARGET;
            int barC = isCurW ? (hit ? Theme.TEAL : Theme.ORANGE) : (d == 0 ? Theme.CARD2 : (hit ? 0xFF3D7C77 : 0xAA5A6E7C));
            k.fillRound(colX, baseY - bh, 64, bh, 10, barC);
            if (d == 0) k.strokeRound(colX, baseY - bh, 64, bh, 10, Theme.LINE, 1f);
            k.textC(String.valueOf(d), colX + 32, baseY - bh - 15, 16, (isCurW || hit) ? Theme.TEAL : Theme.INK2, true);
            String wl = isCurW ? "本周" : ("-" + (7 - i) + " 周");
            k.textC(wl, colX + 32, baseY + 24, 14, isCurW ? Theme.INK : Theme.MUTED, isCurW);
        }
        k.line(lx + 40, baseY + 2, lx + lw - 40, baseY + 2, Theme.LINE, 1.2f);

        // 右：每 4 周基线对比（语速 wpm · 句中停顿次数）
        float rx = 1168, ry = 338, rw = 608, rh = 286;
        card(rx, ry, rw, rh, 22);
        k.textL("每 4 周基线对比", rx + 28, ry + 30, 16, Theme.MUTED, true);
        k.textR("跟读录音自动采样 · 每 " + Progress.BASELINE_EVERY_DAYS + " 天重测", rx + rw - 28, ry + 30, 14, Theme.MUTED, false);
        Progress.Baseline lb = ui.progress.latestBaseline();
        Progress.Baseline pb = ui.progress.previousBaseline();
        if (lb == null) {
            k.wrap("还没有基线：在跟读主屏完成一次有效录音（「跟读评分」读完出分），会自动记录本次语速（wpm）与句中停顿次数；之后每 "
                    + Progress.BASELINE_EVERY_DAYS + " 天重测一次并与上次对比。", rx + 28, ry + 64, rw - 56, 17, Theme.INK2, false, 1.46f, 5);
        } else {
            int since = Math.max(0, ui.todayDays() - lb.day);
            int next = Math.max(0, Progress.BASELINE_EVERY_DAYS - since);
            float c0 = rx + 28, c1 = rx + rw / 2f + 8;
            k.textL("语速（wpm）", c0, ry + 96, 14, Theme.MUTED, false);
            k.textL(lb.wpm + " wpm", c0, ry + 138, 38, Theme.ORANGE, true);
            String wpmDelta = pb == null ? "首次基线 · 下次重测后对比" : ((lb.wpm - pb.wpm >= 0 ? "+" : "") + (lb.wpm - pb.wpm) + " wpm（上次 " + pb.wpm + "）");
            int wpmCol = pb == null ? Theme.MUTED : (lb.wpm >= pb.wpm ? Theme.TEAL : Theme.AMBER);
            k.textEll(wpmDelta, c0, ry + 172, 15, wpmCol, true, rw / 2f - 40);
            k.textL("句中停顿（次，越少越好）", c1, ry + 96, 14, Theme.MUTED, false);
            k.textL(lb.pauses + " 次", c1, ry + 138, 38, Theme.ORANGE, true);
            String pDelta = pb == null ? "首次基线 · 下次重测后对比" : ((lb.pauses - pb.pauses > 0 ? "+" : "") + (lb.pauses - pb.pauses) + " 次（上次 " + pb.pauses + "）");
            int pCol = pb == null ? Theme.MUTED : (lb.pauses <= pb.pauses ? Theme.TEAL : Theme.AMBER);
            k.textEll(pDelta, c1, ry + 172, 15, pCol, true, rw / 2f - 40);
            k.line(rx + 28, ry + 200, rx + rw - 28, ry + 200, Theme.LINE, 1f);
            k.textEll("最近采样：" + (since == 0 ? "今天" : since + " 天前") + " · 下次重测还有 " + next + " 天 · 已采样 " + ui.progress.baselines().size() + " 次",
                    rx + 28, ry + 228, 14, Theme.MUTED, false, rw - 56);
            k.textL("跟读录音在本机计算与保存，不上传", rx + 28, ry + 256, 14, Theme.MUTED, false);
        }

        // 左下：各视频完成小节
        float vx = 144, vy = 640, vw = 760, vh = 290;
        card(vx, vy, vw, vh, 22);
        k.textL("各视频完成小节", vx + 28, vy + 30, 16, Theme.MUTED, true);
        k.textR(ui.progress.totalDoneSections() + " / " + ui.corpus.videos.size() + " 个视频", vx + vw - 28, vy + 30, 14, Theme.MUTED, false);
        List<Model.Video> vs = ui.corpus.videos;
        int show = Math.min(vs.size(), 6);
        float rowH = Math.min(36f, (vh - 78) / Math.max(1, show));
        for (int i = 0; i < show; i++) {
            Model.Video v = vs.get(i);
            float cy = vy + 66 + i * rowH;
            int done = ui.progress.doneCount(v.id), total = Math.max(1, v.sections.length);
            k.textEll(Fmt.capFirst(v.title), vx + 28, cy, 16, v.id.equals(ui.curVideo == null ? "" : ui.curVideo.id) ? Theme.INK : Theme.INK2, false, 440);
            k.bar(vx + 500, cy - 4, 120, 8, done / (float) total, done > 0 ? Theme.TEAL : Theme.CARD2, Theme.CARD2);
            k.textR(done + "/" + total, vx + vw - 28, cy, 15, done > 0 ? Theme.TEAL : Theme.MUTED, false);
        }
        if (vs.size() > show) k.textR("另有 " + (vs.size() - show) + " 个视频 · 全部 " + vs.size() + " 个见在线语料册", vx + vw - 28, vy + vh - 16, 13, Theme.MUTED, false);

        // 右下：今日复习 / 明日队列
        float qx = 920, qy = 640, qw = 856, qh = 290;
        card(qx, qy, qw, qh, 22);
        k.textL("今日复习 · 明日复习队列", qx + 28, qy + 30, 16, Theme.MUTED, true);
        btnI("clock", "reviewOpen", "", "打开今日复习", "打开今日复习 · 到期 " + ui.reviewDueCount() + " / 共 " + ui.progress.reviewCount(),
                qx + qw - 28 - 286, qy + 14, 286, 40, true, false, "", Node.SCROLL_NONE, 20, 16);
        List<ReviewQueue.Item> items = ui.reviewItems();
        if (items.isEmpty()) {
            k.wrap("暂无复习项：在「小节小结」把高频词块加入明日复习队列，次日到期后在这里点「原声带读」并选「记住了 / 忘了」。",
                    qx + 28, qy + 70, qw - 56, 17, Theme.MUTED, false, 1.46f, 2);
        } else {
            float x = qx + 28, y = qy + 68, hh = 38, gap = 8;
            int lim = Math.min(items.size(), 15);
            for (int i = 0; i < lim; i++) {
                ReviewQueue.Item it = items.get(i);
                boolean due = it.dueDay <= ui.todayDays();
                String label = (due ? "● " : "○ ") + Ui.shortTxt(it.text, 16);
                float w = Math.min(qw - 56, k.textW(label, 16, true) + 34);
                if (x + w > qx + qw - 28 && x > qx + 28) { x = qx + 28; y += hh + gap; }
                if (y > qy + qh - 98) break;
                k.fillRound(x, y, w, hh, 19, due ? 0x334FD1C5 : Theme.CARD2);
                k.textC(label, x + w / 2f, y + hh / 2f, 16, due ? Theme.TEAL : Theme.INK2, true);
                x += w + gap;
            }
            if (items.size() > lim) k.textR("另有 " + (items.size() - lim) + " 项", qx + qw - 28, qy + qh - 86, 13, Theme.MUTED, false);
        }
        Progress.Last last = ui.progress.last;
        String lastTxt = (last != null && last.vid != null && !last.vid.isEmpty() && ui.corpus.byId(last.vid) != null)
                ? ("最近练习：" + Fmt.capFirst(ui.corpus.byId(last.vid).title) + " · 小节 " + (last.sec + 1) + " · 第 " + (last.s + 1) + " 句 · 第 " + (last.step + 1) + " 步")
                : "最近练习：尚未开始";
        k.textEll(lastTxt, qx + 28, qy + qh - 20, 14, Theme.MUTED, false, qw - 56);
        hint("‹↑↓←→› 移动焦点 · ‹OK› 打开今日复习 · ‹返回› 首页");
    }
}
