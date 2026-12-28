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

/** WordsPage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class WordsPage extends PageBase {
    WordsPage(Ui ui) { super(ui); }

    void draw() {
        Model.Corpus c = ui.corpus;
        header("生词本 · 词库", "生词本 · 词库",
                "内置 Anki 词库 " + ui.deck.entries + " 词条 / " + ui.deck.forms + " 词形 · 词根 " + ui.deck.withRoots + " 条 / " + ui.deck.rootGroups
                        + " 组 · 功能词 100 · 例句来自在线语料",
                "已收藏 " + ui.vocab.size() + " 词 · 待复习 " + ui.vocab.dueCount());

        String[] tabs = {"生词本", "本节单词", "本视频", "全部内置"};
        float tx = 144, ty = 190, th = 40;
        for (int t = 0; t < tabs.length; t++) {
            String label = tabs[t] + (t == 0 ? " " + ui.vocab.size() : "");
            float w = Math.max(150, k.textW(label, 20, true) + 56);
            int idx = reg("wordTab", String.valueOf(t), "标签 " + tabs[t], "", tx, ty, w, th, 20, Node.SCROLL_NONE);
            boolean sel = ui.wordsTab == t;
            k.fillRound(tx, ty, w, th, 20, sel ? Theme.ORANGE : Theme.CARD2);
            if (!sel) k.strokeRound(tx, ty, w, th, 20, Theme.LINE, 1f);
            k.textC(label, tx + w / 2f, ty + th / 2f, 20, sel ? Theme.DARK_INK : Theme.INK2, true);
            focusIf(idx, tx, ty, w, th, 20);
            tx += w + 14;
        }
        ui.buildWordsCache();
        List<String[]> items = ui.wordsCache;
        float vTop = 244, vBot = 930;
        ui.vpPage[0] = (int) vTop; ui.vpPage[1] = (int) vBot;
        if (items.isEmpty()) {
            card(144, 250, 1632, 150, 22);
            String msg;
            if (ui.wordsTab == 0) msg = "生词本还没有词：在跟读主屏点「选词查词」→ 左右移到不认识的词 → OK 打开单词卡 → 加入生词本。";
            else if (ui.wordsTab == 1) msg = "本节暂无可收藏的实词（功能词不进入词库列表）。";
            else if (ui.wordsTab == 2) msg = "本视频暂无可收藏的实词（先在语料册打开一个视频并进入跟读）。";
            else msg = "内置词库为空。";
            k.textEll(msg, 176, 325, 22, Theme.MUTED, false, 1568);
            ui.pageMaxScroll = 0; ui.pageScroll = 0;
            hint("‹←→› 选标签后 OK 切换 · ‹返回› 首页");
            return;
        }
        float gx = 144, gy = 250, cw = 530, chh = 96, gapX = 20, gapY = 10;
        int rows = (items.size() + 2) / 3;
        float contentBottom = gy + rows * chh + Math.max(0, rows - 1) * gapY;
        int maxSc = Math.max(0, (int) Math.ceil(contentBottom - vBot + 8));
        ui.pageScroll = Math.max(0, Math.min(ui.pageScroll, maxSc));
        ui.pageMaxScroll = maxSc;
        int dy = -ui.pageScroll;
        k.c.save();
        k.c.clipRect(144, vTop, 1776, vBot);
        for (int i = 0; i < items.size(); i++) {
            String[] it = items.get(i);
            int col = i % 3, row = i / 3;
            float x = gx + col * (cw + gapX), y = gy + row * (chh + gapY) + dy;
            int idx = reg("openWordItem", it[5], "词条 " + it[5], "", x, y, cw, chh, 16, Node.SCROLL_PAGE);
            k.fillRound(x, y, cw, chh, 16, Theme.CARD);
            k.strokeRound(x, y, cw, chh, 16, Theme.LINE, 1.2f);
            k.textEll(it[0], x + 18, y + 30, 24, Theme.INK, true, cw - 150);
            if (it[1] != null && !it[1].isEmpty()) k.textEll("/" + it[1] + "/", x + 18, y + 54, 15, Theme.TEAL, false, cw - 40);
            k.textEll(it[2], x + 18, y + 77, 16, Theme.INK2, false, cw - 36);
            boolean teal = "teal".equals(it[4]), vio = "violet".equals(it[4]);
            int bg = teal ? T_BG : vio ? T_VIO : T_MUT;
            int fg = teal ? Theme.TEAL : vio ? Theme.VIOLET : Theme.MUTED;
            String tg = it[3];
            float tw = k.textW(tg, 13, true) + 20;
            float tcx = x + cw - 14 - tw;
            k.fillRound(tcx, y + 14, tw, 24, 12, bg);
            k.textC(tg, tcx + tw / 2f, y + 26, 13, fg, true);
            focusIf(idx, x, y, cw, chh, 16);
        }
        k.c.restore();
        vscroll(1784, vTop, vBot, ui.pageScroll, ui.pageMaxScroll);
        String low = "limit".equals(ui.infoExtra) ? ("仅显示前 90 项（共 " + ui.wordsTotal + " 项）· 切标签缩小范围") : ("共 " + ui.wordsItemsShown + " 项");
        hint("‹↑↓←→› 移动焦点 · ‹OK› 打开单词卡 · ‹返回› 首页 · " + low);
    }
}
