package com.fubao.shadow.ui;

import com.fubao.shadow.core.Fmt;
import com.fubao.shadow.core.Model;
import com.fubao.shadow.core.ReviewQueue;
import com.fubao.shadow.data.OnlineApi;
import java.util.List;

/** ReviewPage —— 本机词块复习队列 + Mac 同步 FSRS-6 复习牌组（同一页面内切换，不改旧节点语义）。 */
final class ReviewPage extends PageBase {
    ReviewPage(Ui ui) { super(ui); }

    void draw() {
        if (ui.srsSyncMode) { drawSrsSync(); return; }

        List<ReviewQueue.Item> items = ui.reviewItems();
        int due = ui.reviewDueCount();
        header("今日复习 · 明日复习队列", "今日复习",
                "原声带读到期词块 · 「记住了」+1 档（间隔 1 → 3 → 7 → 15 天），「忘了」回到今天 · 第 4 轮掌握后移出",
                "共 " + items.size() + " 项 · 今日到期 " + due + " 项");

        float top = 192, rh = 100, gap = 12, lx = 144, lw = 1632;
        float vTop = 186, vBot = 834;
        ui.vpPage[0] = (int) vTop; ui.vpPage[1] = (int) vBot;
        if (items.isEmpty()) {
            card(lx, top, lw, 150, 22);
            k.textC("复习队列为空：在「小节小结」底部把高频词块加入明日复习队列", 960, top + 58, 24, Theme.MUTED, false);
            k.textC("也可以切到「Mac 同步」，在大屏上复习 Mac 端收藏的生词、短语与句块（FSRS-6）", 960, top + 98, 18, Theme.ORANGE, false);
            ui.pageMaxScroll = 0; ui.pageScroll = 0;
            btnI("home", "reviewBack", "", "回首页", "回首页", lx, 372, 220, 54, true, false, "", Node.SCROLL_NONE, 20, 20);
            btnI("library", "reviewSourceToggle", "", "切换到 Mac 同步复习牌组", "Mac 同步", lx + 240, 372, 210, 54, false, false, "", Node.SCROLL_NONE, 20, 20);
            hint("复习队列为空 · ‹OK› 回首页 · 或选「Mac 同步」· ‹返回› 首页");
            return;
        }
        float contentBottom = top + items.size() * rh + Math.max(0, items.size() - 1) * gap;
        int maxSc = Math.max(0, (int) Math.ceil(contentBottom - vBot + 8));
        ui.pageScroll = Math.max(0, Math.min(ui.pageScroll, maxSc));
        ui.pageMaxScroll = maxSc;
        int dy = -ui.pageScroll;
        k.c.save();
        k.c.clipRect(144, vTop, 1776, vBot);
        for (int i = 0; i < items.size(); i++) {
            ReviewQueue.Item it = items.get(i);
            float y = top + i * (rh + gap) + dy;
            boolean isDue = it.dueDay <= ui.todayDays();
            k.shadowDown(lx, y, lw, rh, 18);
            k.gradRound(lx, y, lw, rh, 18, isDue ? 0xFF1F3244 : 0xFF172430, isDue ? 0xFF182838 : 0xFF131E29, true);
            k.strokeRound(lx, y, lw, rh, 18, isDue ? 0xCCFF8B4B : Theme.LINE, isDue ? 1.8f : 1.2f);
            if (isDue) k.fillRound(lx + 6, y + 22, 5, rh - 44, 2.5f, Theme.ORANGE);
            k.fillRound(lx + 22, y + 28, 44, 44, 12, isDue ? Theme.ORANGE : Theme.CARD2);
            k.textC(String.valueOf(i + 1), lx + 42, y + 50, 18, isDue ? Theme.DARK_INK : Theme.INK2, true);
            String txt = it.text == null ? "" : it.text;
            k.textEll(txt, lx + 80, y + 36, 24, Theme.INK, true, 720);
            String meta = ui.reviewStageLabel(it) + " · " + ui.reviewLabel(it)
                    + (it.vid != null && !it.vid.isEmpty() ? " · 来源：小节 " + (it.sec + 1) + " 第 " + (it.si + 1) + " 句" : "");
            k.textEll(meta, lx + 80, y + 72, 15, isDue ? Theme.ORANGE : Theme.MUTED, false, 780);

            float bh = 48;
            float bx = lx + lw - 20 - (156 + 10 + 122 + 10 + 104);
            btnI("play", "reviewPlay", String.valueOf(i), "原声带读 " + Ui.shortTxt(txt, 16), "原声带读", bx, y + 26, 156, bh, false, false, "", Node.SCROLL_PAGE, 24, 17);
            btnI("check", "reviewKnow", String.valueOf(i), "记住了 " + Ui.shortTxt(txt, 16), "记住了", bx + 166, y + 26, 122, bh, false, false, "", Node.SCROLL_PAGE, 24, 17);
            btnI("close", "reviewForgot", String.valueOf(i), "忘了 " + Ui.shortTxt(txt, 16), "忘了", bx + 298, y + 26, 104, bh, false, false, "", Node.SCROLL_PAGE, 24, 17);
        }
        k.c.restore();
        vscroll(1784, vTop, vBot, ui.pageScroll, ui.pageMaxScroll);
        btnI("home", "reviewBack", "", "回首页", "回首页", lx, 848, 200, 50, true, false, "", Node.SCROLL_NONE, 22, 19);
        k.textL("到期项在前 · 记住了顺延 1 / 3 / 7 / 15 天 · 忘了放回今天", lx + 224, 873, 15, Theme.MUTED, false);
        btnI("library", "reviewSourceToggle", "", "切换到 Mac 同步 FSRS 复习牌组", "Mac 同步", lx + lw - 210, 848, 210, 50, false, false, "", Node.SCROLL_NONE, 22, 18);
        hint("‹↑↓←→› 选择 原声带读 / 记住了 / 忘了 · ‹OK› 执行 · 右下「Mac 同步」复习跨端卡片 · ‹返回› 首页");
    }

    private void drawSrsSync() {
        List<OnlineApi.SrsItem> items = ui.srsSyncItems;
        int due = 0;
        for (OnlineApi.SrsItem it : items) if (it.dueDay <= ui.todayDays()) due++;
        header("Mac 同步复习 · FSRS-6 记忆算法", "Mac 同步复习",
                "与 Mac 端生词 / 短语 / 句块牌组实时同步（最后写入胜出） · 「认识」「模糊」「不认识」三档打分直接写回云端",
                ui.srsSyncLoading ? "正在同步…" : "共 " + items.size() + " 张 · 今日到期 " + due + " 张");

        float top = 192, rh = 104, gap = 12, lx = 144, lw = 1632;
        float vTop = 186, vBot = 834;
        ui.vpPage[0] = (int) vTop; ui.vpPage[1] = (int) vBot;

        if (items.isEmpty()) {
            card(lx, top, lw, 210, 22);
            k.textC(ui.srsSyncStatus, 960, top + 56, 24, Theme.INK, true);
            k.textC("使用方式：Mac App「设置 → 跨端复习同步」点「立即同步」，或完成一次复习后自动上传", 960, top + 108, 20, Theme.MUTED, false);
            k.textC("请确认电视「设置与诊断」中的服务地址与 Mac 同步目标一致（默认同为云端服务）", 960, top + 152, 19, Theme.ORANGE, false);
            ui.pageMaxScroll = 0; ui.pageScroll = 0;
            btnI("home", "reviewBack", "", "回首页", "回首页", lx, 432, 200, 52, true, false, "", Node.SCROLL_NONE, 22, 19);
            btnI("library", "reviewSourceToggle", "", "切回本机明日复习队列", "本机队列", lx + 216, 432, 210, 52, false, false, "", Node.SCROLL_NONE, 22, 19);
            btnI("replay", "srsSyncRefresh", "", "刷新 Mac 同步牌组", "刷新牌组", lx + 442, 432, 200, 52, false, false, "", Node.SCROLL_NONE, 22, 19);
            hint("Mac 同步牌组为空 · ‹OK› 返回首页 · 可点「刷新牌组」重新拉取");
            return;
        }

        float contentBottom = top + items.size() * rh + Math.max(0, items.size() - 1) * gap;
        int maxSc = Math.max(0, (int) Math.ceil(contentBottom - vBot + 8));
        ui.pageScroll = Math.max(0, Math.min(ui.pageScroll, maxSc));
        ui.pageMaxScroll = maxSc;
        int dy = -ui.pageScroll;
        k.c.save();
        k.c.clipRect(144, vTop, 1776, vBot);
        int td = ui.todayDays();
        for (int i = 0; i < items.size(); i++) {
            OnlineApi.SrsItem it = items.get(i);
            float y = top + i * (rh + gap) + dy;
            boolean isDue = it.dueDay <= td;
            k.shadowDown(lx, y, lw, rh, 18);
            k.gradRound(lx, y, lw, rh, 18, isDue ? 0xFF1F3244 : 0xFF172430, isDue ? 0xFF182838 : 0xFF131E29, true);
            k.strokeRound(lx, y, lw, rh, 18, isDue ? 0xCCFF8B4B : Theme.LINE, isDue ? 1.8f : 1.2f);
            if (isDue) k.fillRound(lx + 6, y + 24, 5, rh - 48, 2.5f, Theme.ORANGE);
            k.fillRound(lx + 22, y + 30, 44, 44, 12, isDue ? Theme.ORANGE : Theme.CARD2);
            k.textC(String.valueOf(i + 1), lx + 42, y + 52, 18, isDue ? Theme.DARK_INK : Theme.INK2, true);

            String front = it.front == null ? "" : it.front;
            k.textEll(front + (it.ipa != null && !it.ipa.isEmpty() ? "  /" + it.ipa + "/" : ""), lx + 80, y + 36, 23, Theme.INK, true, 640);
            String back = it.back != null && !it.back.isEmpty() ? it.back : "（暂无释义）";
            k.textEll("释义：" + back, lx + 80, y + 70, 16, Theme.INK2, false, 650);
            int dd = it.dueDay - td;
            String dueLabel = dd <= 0 ? "今天到期" : dd + " 天后到期";
            String meta = (isDue ? dueLabel : dueLabel) + " · 复习 " + it.reps + " 次 · 记忆稳定度 "
                    + String.format(java.util.Locale.US, "%.1f", it.stability) + " 天"
                    + (it.courseTitle != null && !it.courseTitle.isEmpty() ? " · " + it.courseTitle : (it.vid != null && !it.vid.isEmpty() ? " · 有原声出处" : ""));
            k.textEll(meta, lx + 80, y + 94, 14, isDue ? Theme.ORANGE : Theme.MUTED, false, 660);

            float bh = 48;
            float bx = lx + lw - 20 - 438;
            btnI("play", "srsSyncPlay", String.valueOf(i), "播放原声 " + Ui.shortTxt(front, 16), "播放", bx, y + 28, 104, bh, false, false, "", Node.SCROLL_PAGE, 24, 17);
            btnI("close", "srsSyncForgot", String.valueOf(i), "不认识 " + Ui.shortTxt(front, 16), "不认识", bx + 114, y + 28, 112, bh, false, false, "", Node.SCROLL_PAGE, 24, 17);
            btnI("clock", "srsSyncHard", String.valueOf(i), "模糊 " + Ui.shortTxt(front, 16), "模糊", bx + 236, y + 28, 96, bh, false, false, "", Node.SCROLL_PAGE, 24, 17);
            btnI("check", "srsSyncGood", String.valueOf(i), "认识 " + Ui.shortTxt(front, 16), "认识", bx + 342, y + 28, 96, bh, true, false, "", Node.SCROLL_PAGE, 24, 17);
        }
        k.c.restore();
        vscroll(1784, vTop, vBot, ui.pageScroll, ui.pageMaxScroll);

        btnI("home", "reviewBack", "", "回首页", "回首页", lx, 848, 200, 50, true, false, "", Node.SCROLL_NONE, 22, 19);
        btnI("library", "reviewSourceToggle", "", "切回本机明日复习队列", "本机队列", lx + 216, 848, 210, 50, false, true, "", Node.SCROLL_NONE, 22, 19);
        btnI("replay", "srsSyncRefresh", "", "刷新 Mac 同步牌组", "刷新牌组", lx + 442, 848, 200, 50, false, false, "", Node.SCROLL_NONE, 22, 19);
        k.textEll(ui.srsSyncStatus, lx + 664, 874, 15, Theme.MUTED, false, 900);
        hint("‹↑↓←→› 选择 播放 / 不认识 / 模糊 / 认识 · ‹OK› 执行并同步 Mac · 「本机队列」切回 · ‹返回› 首页");
    }
}
