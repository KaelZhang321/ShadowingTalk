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

/** WordModal —— 由 Pages 拆分出的独立浮层绘制类。 */
final class WordModal extends PageBase {
    WordModal(Ui ui) { super(ui); }

    void draw() {
        k.fillRound(0, 0, 1920, 1080, 0, 0xE0060B11);
        float px = 320, py = 92, pw = 1280, ph = 848; // 92..940
        panel(px, py, pw, ph, 26);
        final WordResolver.WordInfo wi = ui.wordInfo;
        if (wi == null) return;
        final Deck.Entry e = wi.e;
        final String key = ui.wordKey == null ? "" : ui.wordKey;
        final float byY = py + ph - 88;

        // 按钮先注册（foc=0 → AI 解析单词）
        float bxx = px + 40;
        btnI("spark", "aiWord", "", "AI 解析单词", "AI 解析单词", bxx, byY, 232, 56, true, false, "", Node.SCROLL_NONE, 16, 20); bxx += 244;
        boolean added = ui.vocab.contains(key);
        btnI(added ? "check" : "plus", "addWord", "", added ? "移出生词本" : "加入生词本", added ? "已在生词本 · 移出" : "加入生词本", bxx, byY, 256, 56, false, added, "", Node.SCROLL_NONE, 16, 20); bxx += 268;
        btnI("replay", "wordReplay", "", "回原句重听", "回原句重听", bxx, byY, 208, 56, false, false, "", Node.SCROLL_NONE, 16, 20); bxx += 220;
        btnI("close", "wordClose", "", "关闭单词卡", "关闭", bxx, byY, 128, 56, false, false, "", Node.SCROLL_NONE, 16, 20);
        k.textR("←→↑↓ 移动 · OK 执行 · 返回 关闭", px + pw - 36, byY + 28, 15, Theme.MUTED, false);

        // 头部
        String kd = k.ellipsize(key, 50, true, 760);
        k.textL(kd, px + 40, py + 62, 50, Theme.INK, true);
        float kw = k.textW(kd, 50, true);
        if (wi.raw != null && !wi.raw.isEmpty() && !wi.raw.equals(key)) {
            k.textL("原文 " + wi.raw, px + 40 + kw + 22, py + 74, 18, Theme.MUTED, false);
        }
        String srcTag = e == null ? "内置词库未收录" : (e.fx ? "功能词 · 100 词表" : (e.r.length > 0 ? "含词根拆解 · 词根 " + e.r.length + " 个" : "语境记忆"));
        float tw = k.textW(srcTag, 15, true) + 28;
        k.fillRound(px + pw - 40 - tw, py + 40, tw, 30, 15, e == null ? T_RED : T_BG);
        k.textC(srcTag, px + pw - 40 - tw / 2f, py + 55, 15, e == null ? Theme.RED : Theme.TEAL, true);

        float hx = px + 40, hy = py + 108;
        if (e != null) {
            if (e.p != null && !e.p.isEmpty()) {
                String ph0 = "/" + e.p + "/";
                k.textL(ph0, hx, hy, 22, Theme.TEAL, false);
                hx += k.textW(ph0, 22, false) + 18;
            }
            String pos = WordResolver.posZh(e);
            if (pos != null && !pos.isEmpty()) {
                float pwid = k.textW(pos, 16, true) + 24;
                k.fillRound(hx, hy - 15, pwid, 30, 15, T_VIO);
                k.textC(pos, hx + pwid / 2f, hy, 16, Theme.VIOLET, true);
                hx += pwid + 16;
            }
            if (wi.note != null && !wi.note.isEmpty()) {
                k.textEll(wi.note, hx, hy, 17, Theme.AMBER, false, px + pw - 40 - hx);
            }
        }
        k.line(px + 40, py + 138, px + pw - 40, py + 138, Theme.LINE, 1.2f);

        float cTop = py + 152, cBot = byY - 16;
        k.c.save();
        k.c.clipRect(px + 36, cTop - 6, px + pw - 36, cBot);

        float y = cTop;
        if (e == null) {
            String msg = "内置词库未收录「" + wi.raw + "」。" + (wi.note != null && !wi.note.isEmpty() ? "词形线索：" + wi.note + "。" : "")
                    + "它可能是人名 / 地名、专业术语或新词形；结合原句语境理解，或按「AI 解析单词」查看模板提示后可交给 LLM。";
            k.wrap(msg, px + 40, y, pw - 80, 24, Theme.INK2, false, 1.45f, 5);
            y += 150;
        } else {
            // 词义
            String zh = e.zh == null || e.zh.isEmpty() ? "—" : e.zh;
            float zhH = k.wrap(zh, px + 40, y, pw - 80, 30, Theme.INK, true, 1.32f, 2);
            y += zhH + 16;

            // 词根词缀
            k.textL("词根词缀", px + 40, y + 10, 15, Theme.TEAL, true);
            if (e.r.length > 0) {
                int maxR = Math.min(e.r.length, y < cTop + 150 ? 4 : 2);
                for (int i = 0; i < maxR; i++) {
                    Deck.RootPart rp = e.r[i];
                    float ry = y + 44 + i * 34;
                    if (ry > cBot - 30) break;
                    k.textL(rp.part, px + 40, ry, 22, Theme.ORANGE, true);
                    float kindW = 0;
                    if (rp.kind != null && !rp.kind.isEmpty()) {
                        float kdw = k.textW(rp.kind, 13, true) + 18;
                        float kdx = px + pw - 40 - kdw;
                        k.fillRound(kdx, ry - 13, kdw, 26, 13, T_MUT);
                        k.textC(rp.kind, kdx + kdw / 2f, ry, 13, Theme.MUTED, true);
                        kindW = kdw + 12;
                    }
                    k.textEll(rp.gloss, px + 210, ry, 19, Theme.INK2, false, pw - 80 - 170 - kindW);
                }
                y += 44 + maxR * 34 + 10;
            } else {
                String txt = e.fx ? "功能词不做词根拆解；难点在弱读与连读，一带而过、重音落在相邻实词上。"
                        : "规则词表未命中词根（基础词 / 借词 / 术语常见）；可整体当词块记，或让 AI 补充词源。";
                k.textEll(txt, px + 132, y + 10, 17, Theme.MUTED, false, pw - 180);
                y += 40;
            }

            // 相似词 / 同族词（可跳转节点）
            if (e.s.length > 0 && y + 40 < cBot - 40) {
                k.textL("相似词 / 同族词", px + 40, y + 12, 15, Theme.TEAL, true);
                y += 36;
                float sx2 = px + 40, sy2 = y;
                for (int i = 0; i < e.s.length && i < 12; i++) {
                    String sw = e.s[i];
                    if (sw == null || sw.isEmpty()) continue;
                    float w = k.textW(sw, 19, true) + 30;
                    if (sx2 + w > px + pw - 40 && sx2 > px + 40) { sx2 = px + 40; sy2 += 44; }
                    if (sy2 + 38 > cBot - 30) break;
                    int idx = reg("wordJump", sw, "跳转 " + sw, "", sx2, sy2, w, 38, 19, Node.SCROLL_NONE);
                    k.fillRound(sx2, sy2, w, 38, 19, Theme.CARD2);
                    k.strokeRound(sx2, sy2, w, 38, 19, Theme.LINE, 1f);
                    k.textC(sw, sx2 + w / 2f, sy2 + 19, 19, Theme.INK, true);
                    if (on(idx)) { k.focusRing(sx2, sy2, w, 38, 19); k.textC(sw, sx2 + w / 2f, sy2 + 19, 19, Theme.DARK_INK, true); }
                    sx2 += w + 10;
                }
                y = sy2 + 38 + 14;
            }

            // 记忆法
            if (e.m != null && !e.m.isEmpty() && y + 50 < cBot - 30) {
                k.textL("记忆法", px + 40, y + 10, 15, Theme.TEAL, true);
                float mh = k.wrap(e.m, px + 40, y + 28, pw - 80, 19, Theme.INK2, false, 1.45f, 3);
                y += 28 + mh + 12;
            }
            if (e.wk != null && !e.wk.isEmpty() && y + 30 < cBot - 30) {
                k.textEll("弱读 / 语流：" + e.wk, px + 40, y + 10, 17, Theme.MUTED, false, pw - 80);
                y += 30;
            }
        }

        // 原句出处
        if (ui.wordCtx != null && ui.wordCtx.s != null && y + 76 < cBot) {
            Model.Sentence cs = ui.wordCtx.s;
            String src = ui.wordCtx.same && ui.wordCtx.v != null && ui.curVideo != null && ui.wordCtx.v.id.equals(ui.curVideo.id)
                    ? "本句 · 小节 " + (ui.wordCtx.secIdx + 1) + " · 第 " + (ui.wordCtx.si + 1) + " 句"
                    : (ui.wordCtx.v != null ? "例句 · " + (ui.wordCtx.src != null && !ui.wordCtx.src.isEmpty() ? ui.wordCtx.src
                    : (ui.wordCtx.v.channel + "《" + Fmt.capFirst(ui.wordCtx.v.title) + "》· 小节 " + (ui.wordCtx.secIdx + 1))) : "例句");
            float bh2 = 52 + k.wrapH(cs.text, pw - 120, 20, false, 1.38f, 2);
            k.fillRound(px + 40, y, pw - 80, bh2, 14, Theme.CARD2);
            chip("原句", px + 58, y + 12, 26, T_ORG, Theme.ORANGE, 13);
            k.textEll(src, px + 116, y + 25, 15, Theme.MUTED, false, pw - 200);
            k.wrap(cs.text, px + 60, y + 44, pw - 120, 20, Theme.INK2, false, 1.38f, 2);
        }
        k.c.restore();
    }
}
