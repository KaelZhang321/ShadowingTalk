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

/** LevelPage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class LevelPage extends PageBase {
    LevelPage(Ui ui) { super(ui); }

    void draw() {
        List<Model.Sentence> test = ui.levelSentences();
        header("听力自测定级", "3 句听力自测 · 使用者档位",
                "盲听当前小节前 3 句（不看原文），按能听懂的比例选档；语料册会按档位自动隐藏太难的内容，可随时重测",
                "当前档位：" + ui.levelName());

        // 左卡：三档选择（节点 0/1/2 对应 泛听档 / 精练档 / 暂缓档，进入页面默认焦点落在当前档）
        float lx = 144, ly = 190, lw = 760, lh = 620;
        card(lx, ly, lw, lh, 22);
        k.textL("选择档位", lx + 30, ly + 34, 17, Theme.TEAL, true);
        k.textR("OK 设定 · 即时生效", lx + lw - 30, ly + 34, 14, Theme.MUTED, false);
        String[][] lv = {
                {"1", "泛听档", "能听懂 90%+ 的内容", "推荐全部难度 A2 / B1 / B2 · 语料册不隐藏"},
                {"2", "精练档", "能听懂 70–90% 的内容", "推荐 A2 / B1 · 语料册自动隐藏 B2"},
                {"3", "暂缓档", "能听懂不足 70% 的内容", "先打基础 · 语料册只显示 A2，隐藏 B1 / B2"}
        };
        String[] lvBadge = {"90%+", "70–90%", "<70%"};
        int[] lvBg = {T_BG, T_VIO, T_AMB}, lvFg = {Theme.TEAL, Theme.VIOLET, Theme.AMBER};
        float oy = ly + 58, oh = 138, og = 12;
        for (int i = 0; i < lv.length; i++) {
            boolean sel = ui.userLevel == (i + 1);
            float yy = oy + i * (oh + og);
            int idx = reg("levelPick", lv[i][0], "选档 " + lv[i][1] + "（" + lv[i][2] + "）", "", lx + 28, yy, lw - 56, oh, 20, Node.SCROLL_NONE);
            k.fillRound(lx + 28, yy, lw - 56, oh, 20, sel ? 0xFF1F3448 : Theme.CARD2);
            k.strokeRound(lx + 28, yy, lw - 56, oh, 20, sel ? Theme.ORANGE : Theme.LINE, sel ? 2.2f : 1.2f);
            // 单选指示：当前档 = 橙色实心圆 + 对勾；其它 = 空心圆
            float rcx = lx + 68, rcy = yy + 44;
            if (sel) {
                k.fillCircle(rcx, rcy, 15, Theme.ORANGE);
                k.icon("check", rcx, rcy, 17, Theme.DARK_INK);
            } else {
                k.strokeCircle(rcx, rcy, 13, Theme.LINE2, 2.2f);
            }
            k.textL(lv[i][1], lx + 98, yy + 38, 27, Theme.INK, true);
            chip(lvBadge[i], lx + 98 + k.textW(lv[i][1], 27, true) + 16, yy + 22, 28, lvBg[i], lvFg[i], 14);
            if (sel) {
                String ct = "当前档位";
                chip(ct, lx + lw - 28 - 24 - chipW(ct, 28, 14), yy + 22, 28, T_ORG, Theme.ORANGE, 14);
            }
            k.textL(lv[i][2], lx + 98, yy + 82, 18, Theme.INK2, false);
            k.textL(lv[i][3], lx + 98, yy + 112, 15.5f, Theme.MUTED, false);
            focusIf(idx, lx + 28, yy, lw - 56, oh, 20);
        }
        k.wrap("当前：" + ui.levelName() + " · " + ui.levelDesc(), lx + 30, ly + lh - 66, lw - 60, 15, Theme.TEAL, false, 1.4f, 2);

        // 右卡：3 句听力自测句 + 试听
        float rx = 928, ry = 190, rw = 848, rh = 620;
        card(rx, ry, rw, rh, 22);
        k.textL("3 句听力自测（当前小节）", rx + 30, ry + 34, 17, Theme.TEAL, true);
        k.textR("先盲听试听 · 再凭理解估算", rx + rw - 30, ry + 34, 14, Theme.MUTED, false);
        if (test.isEmpty()) {
            k.textC("当前小节暂无可试听句子", rx + rw / 2f, ry + 200, 22, Theme.MUTED, false);
        } else {
            float sy = ry + 58, sh = 158, sg = 10;
            for (int i = 0; i < test.size() && i < 3; i++) {
                Model.Sentence s = test.get(i);
                float yy = sy + i * (sh + sg);
                k.fillRound(rx + 28, yy, rw - 56, sh, 18, Theme.CARD2);
                k.strokeRound(rx + 28, yy, rw - 56, sh, 18, Theme.LINE, 1f);
                k.fillRound(rx + 44, yy + 16, 40, 30, 10, T_ORG);
                k.textC(String.valueOf(i + 1), rx + 64, yy + 31, 16, Theme.ORANGE, true);
                k.textL(Fmt.fmtSec(s.startMs / 1000) + "–" + Fmt.fmtSec(s.endMs / 1000) + " · " + s.words.length + " 词 · "
                                + String.format(Locale.US, "%.1f", s.durMs / 1000.0) + " 秒",
                        rx + 98, yy + 32, 14, Theme.MUTED, false);
                btnI("play", "levelPlay", String.valueOf(i), "试听第 " + (i + 1) + " 句", "试听", rx + rw - 28 - 12 - 108, yy + 16, 108, 36, false, false, "", Node.SCROLL_NONE, 18, 15);
                k.wrap(s.text, rx + 44, yy + 60, rw - 88, 21, Theme.INK, true, 1.36f, 3);
            }
            if (test.size() < 3) k.textL("本小节只有 " + test.size() + " 句，自测句数相应减少", rx + 30, ry + rh - 76, 14, Theme.MUTED, false);
        }
        k.wrap("定级只是推荐：可在语料册点「显示全部难度」临时查看全部，或随时回到本页重测改档。", rx + 30, ry + rh - 52, rw - 60, 14, Theme.MUTED, false, 1.4f, 2);

        btnI("home", "levelBack", "", "回首页", "回首页", 144, 828, 220, 52, true, false, "", Node.SCROLL_NONE, 20, 20);
        btnI("library", "shelf", "", "去在线语料册看看", "去语料册看看（按档位过滤）", 378, 828, 340, 52, false, false, "", Node.SCROLL_NONE, 20, 19);
        hint("‹↑↓› 选档位 · ‹OK› 设定并即时生效 · ‹←→› 到试听 / 回首页 / 语料册 · ‹返回› 首页");
    }
}
