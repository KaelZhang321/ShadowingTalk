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

/** ReviewPage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class ReviewPage extends PageBase {
    ReviewPage(Ui ui) { super(ui); }

    void draw() {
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
            k.textC("加入后次日到期，会出现在这里（首页「今日复习」卡片同步显示数量）", 960, top + 98, 17, Theme.MUTED, false);
            ui.pageMaxScroll = 0; ui.pageScroll = 0;
            btnI("home", "reviewBack", "", "回首页", "回首页", lx, 372, 220, 54, true, false, "", Node.SCROLL_NONE, 20, 20);
            hint("复习队列为空 · ‹OK› 回首页 · ‹返回› 首页");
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
            k.textEll(txt, lx + 80, y + 36, 24, Theme.INK, true, 760);
            String meta = ui.reviewStageLabel(it) + " · " + ui.reviewLabel(it)
                    + (it.vid != null && !it.vid.isEmpty() ? " · 来源：小节 " + (it.sec + 1) + " 第 " + (it.si + 1) + " 句" : "");
            k.textEll(meta, lx + 80, y + 72, 15, isDue ? Theme.ORANGE : Theme.MUTED, false, 820);
            float bh = 48;
            float bx = lx + lw - 20 - (156 + 10 + 122 + 10 + 104);
            btnI("play", "reviewPlay", String.valueOf(i), "原声带读 " + Ui.shortTxt(txt, 16), "原声带读", bx, y + 26, 156, bh, false, false, "", Node.SCROLL_PAGE, 24, 17);
            btnI("check", "reviewKnow", String.valueOf(i), "记住了 " + Ui.shortTxt(txt, 16), "记住了", bx + 166, y + 26, 122, bh, false, false, "", Node.SCROLL_PAGE, 24, 17);
            btnI("close", "reviewForgot", String.valueOf(i), "忘了 " + Ui.shortTxt(txt, 16), "忘了", bx + 298, y + 26, 104, bh, false, false, "", Node.SCROLL_PAGE, 24, 17);
        }
        k.c.restore();
        vscroll(1784, vTop, vBot, ui.pageScroll, ui.pageMaxScroll);
        btnI("home", "reviewBack", "", "回首页", "回首页", lx, 848, 200, 50, true, false, "", Node.SCROLL_NONE, 22, 19);
        k.textL("到期项在前：「记住了」+1 档并顺延到 1 / 3 / 7 / 15 天后；「忘了」把到期日改回今天，稍后可再练一次", lx + 224, 873, 15, Theme.MUTED, false);
        hint("‹↑↓←→› 选择 原声带读 / 记住了 / 忘了 · ‹OK› 执行 · 首页「今日复习」卡片进入 · ‹返回› 首页");
    }
}
