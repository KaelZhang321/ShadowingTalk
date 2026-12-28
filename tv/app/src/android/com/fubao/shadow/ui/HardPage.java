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

/** HardPage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class HardPage extends PageBase {
    HardPage(Ui ui) { super(ui); }

    void draw() {
        List<Ui.HardItem> items = ui.hardItems();
        Model.Sentence cur = ui.curSentence();
        header("难点屏", "单练难点 · " + ui.curSents.length + " 句",
                "勾选要单练的音变点，其余句子自动跳过 · 不评分、不排名", "已选 " + ui.hardCheckedCount() + " / " + Math.max(ui.hardCount, items.size()));

        float top = 194, hgt = 66, gap = 10, lx = 144, lw = 1632;
        if (items.isEmpty()) {
            card(lx, top, lw, 130, 20);
            k.textC("本小节没有预标音变点，直接按 OK 进入下一步", 960, top + 65, 24, Theme.MUTED, false);
        } else {
            float vTop = 188, vBot = 812;
            ui.vpPage[0] = (int) vTop; ui.vpPage[1] = (int) vBot;
            int shown = ui.hardChecked.length;
            float contentBottom = top + shown * hgt + Math.max(0, shown - 1) * gap;
            int maxSc = Math.max(0, (int) Math.ceil(contentBottom - vBot + 8));
            ui.pageScroll = Math.max(0, Math.min(ui.pageScroll, maxSc));
            ui.pageMaxScroll = maxSc;
            int dy = -ui.pageScroll;
            k.c.save();
            k.c.clipRect(144, vTop, 1776, vBot);
            for (int i = 0; i < shown && i < items.size(); i++) {
                Ui.HardItem h = items.get(i);
                float y = top + i * (hgt + gap) + dy;
                boolean ck = ui.hardChecked[i];
                int idx = reg("mark", String.valueOf(i), "难点 " + (i + 1) + " " + h.type + " " + h.from, "", lx, y, lw, hgt, 16, Node.SCROLL_PAGE);
                k.fillRound(lx, y, lw, hgt, 16, ck ? 0xFF1E3346 : Theme.CARD);
                k.strokeRound(lx, y, lw, hgt, 16, ck ? 0x88FF8247 : Theme.LINE, ck ? 1.8f : 1.2f);
                float bx = lx + 22, bcy = y + hgt / 2f;
                k.fillRound(bx, bcy - 14, 28, 28, 8, ck ? Theme.ORANGE : Theme.CARD2);
                if (!ck) k.strokeRound(bx, bcy - 14, 28, 28, 8, Theme.LINE, 1.6f);
                if (ck) {
                    k.line(bx + 7, bcy, bx + 12, bcy + 6, Theme.DARK_INK, 3.5f);
                    k.line(bx + 12, bcy + 6, bx + 21, bcy - 6, Theme.DARK_INK, 3.5f);
                }
                float tx = lx + 68;
                tx += chip("第 " + (h.si + 1) + " 句", tx, y + 18, 30, T_MUT, Theme.INK2, 14) + 10;
                tx += chip(h.type, tx, y + 18, 30, T_AMB, Theme.AMBER, 14) + 8;
                k.textL(Steps.stars(h.type), tx, y + 33, 15, Theme.AMBER, true);
                k.textEll(h.from + " → " + h.to, lx + 420, y + hgt / 2f, 22, Theme.INK, true, 620);
                k.textEll(h.hint, lx + 1060, y + hgt / 2f, 17, Theme.MUTED, false, lw - 1080);
                focusIf(idx, lx, y, lw, hgt, 16);
            }
            k.c.restore();
            vscroll(1784, vTop, vBot, ui.pageScroll, ui.pageMaxScroll);
        }
        // 当前句提示条
        if (cur != null) {
            k.fillRound(lx, 824, lw, 54, 14, Theme.CARD2);
            k.textL("当前句 · 第 " + (ui.P.s + 1) + " 句", lx + 22, 851, 15, Theme.TEAL, true);
            k.textEll(cur.text, lx + 190, 851, 19, Theme.INK2, false, lw - 220);
        }
        btnI("arrowRight", "hardDone", "", "进入下一步", "进入下一步 · 第 " + (ui.P.step + 2) + " 步", lx, 892, 360, 44, true, false, "", Node.SCROLL_NONE, 22, 19);
        hint("‹↑↓› 移动 · ‹OK› 勾选 / 取消 · 再次 ‹OK› 进入下一步（若焦点在按钮） · ‹返回› 跟读主屏");
    }
}
