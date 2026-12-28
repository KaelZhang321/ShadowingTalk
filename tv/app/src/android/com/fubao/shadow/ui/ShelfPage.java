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

/** ShelfPage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class ShelfPage extends PageBase {
    ShelfPage(Ui ui) { super(ui); }

    /**
     * v1.4 在线语料册：左侧筛选栏（档位 + 四组单行滑动胶囊 + 结果摘要）+ 右侧 3 列 16:9 封面网格。
     * 设计依据：Android TV 10-foot 指南（侧边导航省纵向空间、一屏信息克制、焦点清晰）；
     * 胶囊条只占一行高度，课程/频道/主题再多也不挤压卡片区；屏外卡片只注册焦点节点、跳过绘制与封面加载。
     */
    void draw() {
        Model.Corpus c = ui.corpus;
        int hidden = ui.shelfHiddenCount();
        List<Model.Video> list = ui.shelfVideos();
        header("在线语料册", "在线语料册",
                "在线课程 · 目录 / 字幕 / 音频流均向在线服务请求（哔哩哔哩 / YouTube）· 档位「" + ui.levelName() + "」",
                "显示 " + list.size() + " 个（音频可播 " + Shelf.playableCount(c) + "）" + (hidden > 0 ? " · 按档位隐藏 " + hidden + " 个" : ""));

        // ---------------- 左侧筛选栏（x 144–496）：档位卡 + 来源 / 分级 / 时长 / 主题 + 结果摘要
        float sx = L, sy = 200, sw = 352, sh = 736;
        card(sx, sy, sw, sh, 24);
        float ix = sx + 22, iw = sw - 44;

        k.textL("使用者档位", ix, sy + 30, 13.5f, Theme.TEAL, true);
        k.textEll(ui.levelName(), ix, sy + 56, 19, ui.userLevel >= 2 && !ui.shelfShowAll ? Theme.AMBER : Theme.TEAL, true, iw);
        String lvNote;
        if (ui.userLevel == 0) lvNote = "未测 · 不隐藏内容，可做 3 句自测定级";
        else if (ui.shelfShowAll) lvNote = "已显示全部难度（忽略档位隐藏）";
        else if (ui.userLevel == 1) lvNote = "全部难度可见";
        else if (ui.userLevel == 2) lvNote = "自动隐藏 B2" + (hidden > 0 ? "（" + hidden + " 个）" : "");
        else lvNote = "只显示 A2 · 隐藏 B1 / B2" + (hidden > 0 ? "（" + hidden + " 个）" : "");
        k.textEll(lvNote, ix, sy + 80, 13.5f, Theme.MUTED, false, iw);
        btn("shelfAll", "", ui.shelfShowAll ? "按档位隐藏太难内容" : "显示全部难度（忽略档位）",
                ui.shelfShowAll ? "按档位隐藏" : "显示全部难度", ix, sy + 92, 190, 38, false, ui.shelfShowAll, "", Node.SCROLL_NONE, 19, 15);
        btn("levelTest", "", "听力自测定级", "自测定级", ix + 200, sy + 92, 108, 38, false, false, "", Node.SCROLL_NONE, 19, 15);
        k.line(ix, sy + 144, ix + iw, sy + 144, Theme.LINE, 1f);

        // 四组筛选：每组一行高（组名 + 单行滑动胶囊条），选项再多也不换行挤压卡片区
        List<String> chs = new ArrayList<String>();
        chs.add(Shelf.ALL); chs.addAll(Shelf.channels(c));
        String[] lvs = {"全部", "A1", "A2", "B1", "B2", "C1"};
        List<String> tps = new ArrayList<String>();
        tps.add(Shelf.ALL); tps.addAll(Shelf.topics(c));
        float fy = sy + 160;
        fy = filterStrip(0, "来源", "filterSrc", ui.shelfSrc, chs, null, ix, fy, iw) + 8;
        fy = filterStrip(1, "分级", "filterLevel", ui.shelfLevel, Arrays.asList(lvs), c, ix, fy, iw) + 8;
        fy = filterStrip(2, "时长", "filterDur", ui.shelfDur, Arrays.asList(Shelf.DURATIONS), null, ix, fy, iw) + 8;
        fy = filterStrip(3, "主题", "filterTopic", ui.shelfTopic, tps, null, ix, fy, iw) + 6;

        // 第 5 组「音频」筛选：单行双胶囊（全部 / 仅看可播放），filter 前缀自动支持左右切换与 OK 应用
        final float ay = fy, ah = 36, afs = 15f;
        String curAu = ui.shelfOnlyPlayable ? Shelf.PLAYABLE : Shelf.ALL;
        k.textL("音频", ix, ay + 23, 14, Theme.TEAL, true);
        String[] auVals = Shelf.AUDIO_FILTER;
        float ax0 = ix + 46, aw0 = 84, aw1 = iw - 46 - aw0 - 8;
        for (int i = 0; i < auVals.length; i++) {
            String val = auVals[i];
            boolean sel = val.equals(curAu);
            float cx0 = ax0 + (i == 0 ? 0 : aw0 + 8);
            float cw0 = i == 0 ? aw0 : aw1;
            int idx = reg("filterAudio", val, "音频 " + val, "", cx0, ay, cw0, ah, 18, Node.SCROLL_NONE);
            k.fillRound(cx0, ay, cw0, ah, 18, sel ? 0xFF27435A : Theme.CARD2);
            k.strokeRound(cx0, ay, cw0, ah, 18, sel ? Theme.ORANGE : Theme.LINE, sel ? 1.8f : 1f);
            k.textC(val, cx0 + cw0 / 2f, ay + ah / 2f, afs, sel ? Theme.ORANGE : Theme.INK2, sel);
            focusIf(idx, cx0, ay, cw0, ah, 18);
        }

        // 结果摘要：当前筛选下的数量 / 隐藏数 / 总时长 / 句数 / 难度分布（紧凑排版，为「音频」筛选行留出空间）
        float ry = ay + ah + 12;
        k.line(ix, ry, ix + iw, ry, Theme.LINE, 1f);
        k.textL("当前结果", ix, ry + 20, 13.5f, Theme.TEAL, true);
        String cntTxt = String.valueOf(list.size());
        k.textL(cntTxt, ix, ry + 60, 36, Theme.INK, true);
        k.textL("个视频", ix + k.textW(cntTxt, 36, true) + 10, ry + 58, 15, Theme.MUTED, false);
        if (hidden > 0) {
            String ht = "隐藏 " + hidden;
            float hw2 = k.textW(ht, 13, true) + 20;
            k.fillRound(ix + iw - hw2, ry + 36, hw2, 24, 12, T_AMB);
            k.textC(ht, ix + iw - hw2 / 2f, ry + 48, 13, Theme.AMBER, true);
        }
        int durSum = 0, sentSum = 0;
        int[] lc = new int[6];
        for (Model.Video v : list) {
            durSum += Math.max(0, v.durationSec);
            sentSum += Math.max(0, v.totalSentences);
            int li = levelIdx(v.level);
            if (li >= 0) lc[li]++;
        }
        k.textL("总时长", ix, ry + 92, 13.5f, Theme.MUTED, false);
        k.textR(Fmt.minutesLabel(durSum), ix + iw, ry + 92, 15, Theme.INK2, true);
        k.textL("句子总数", ix, ry + 114, 13.5f, Theme.MUTED, false);
        k.textR(sentSum + " 句", ix + iw, ry + 114, 15, Theme.INK2, true);
        k.line(ix, ry + 128, ix + iw, ry + 128, Theme.LINE, 1f);
        k.textL("难度分布（CEFR 估算）", ix, ry + 150, 13.5f, Theme.MUTED, false);
        float by2 = ry + 160;
        k.fillRound(ix, by2, iw, 10, 5, Theme.CARD2);
        float bx = ix;
        int tot = Math.max(1, list.size());
        for (int li = 0; li < 6; li++) {
            if (lc[li] <= 0) continue;
            float segW = iw * lc[li] / tot;
            k.fillRound(bx, by2, Math.max(4, segW - 2), 10, 5, Theme.levelColor(LV6[li]));
            bx += segW;
        }
        for (int li = 0; li < 6; li++) {
            float lx = ix + (li % 3) * 104, ly = ry + 188 + (li / 3) * 22;
            k.fillCircle(lx + 5, ly - 4, 4.5f, Theme.levelColor(LV6[li]));
            k.textL(LV6[li] + "  " + lc[li], lx + 15, ly, 13, Theme.INK2, lc[li] > 0);
        }
        k.line(ix, sy + sh - 52, ix + iw, sy + sh - 52, Theme.LINE, 1f);
        k.textL("‹←→› 移动 · ‹OK› 应用", ix, sy + sh - 30, 13.5f, Theme.MUTED, false);
        k.textL("‹↑↓› 换筛选组 / 进卡片 · ‹返回› 首页", ix, sy + sh - 10, 13.5f, Theme.MUTED, false);

        // ---------------- 右侧 3 列 16:9 封面网格（x 516–1776）：一屏 2 整行共 6 张，屏外卡片只注册节点不绘制
        float gx0 = 516, cw = 407, th = cw * 9f / 16f, chh = 333, gy = 20;
        float top = 200, vTop = 198, vBot = 938;
        ui.vpPage[0] = (int) vTop; ui.vpPage[1] = (int) vBot;
        if (list.isEmpty()) {
            card(gx0, top, R - gx0, 170, 22);
            String empty = hidden > 0
                    ? "当前「" + ui.levelName() + "」+ 筛选下没有可显示的课程（按档位隐藏 " + hidden + " 个）· 可点左侧「显示全部难度」或自测定级"
                    : (ui.shelfOnlyPlayable
                        ? "当前筛选下没有可播放音频的课程 · 可在左侧「音频」行切回「全部」或放宽来源 / 主题"
                        : "该筛选下暂无课程，按方向键换 来源 / 分级 / 时长 / 主题");
            k.textC(k.ellipsize(empty, 24, false, (int) (R - gx0 - 72)), (gx0 + R) / 2f, top + 85, 24, Theme.MUTED, false);
            ui.pageMaxScroll = 0; ui.pageScroll = 0;
            hint("‹←→↑↓› 移动焦点 · ‹OK› 确认 · ‹返回› 首页");
            return;
        }
        int cols = 3;
        int rows = (list.size() + cols - 1) / cols;
        float contentBottom = top + rows * chh + Math.max(0, rows - 1) * gy;
        int maxSc = Math.max(0, (int) Math.ceil(contentBottom - vBot + 8));
        ui.pageScroll = Math.max(0, Math.min(ui.pageScroll, maxSc));
        ui.pageMaxScroll = maxSc;
        int dy = -ui.pageScroll;
        k.c.save();
        k.c.clipRect(gx0 - 8, vTop, R + 4, vBot + 2);
        for (int i = 0; i < list.size(); i++) {
            Model.Video v = list.get(i);
            float x = gx0 + (i % cols) * (cw + gy), yy = top + (i / cols) * (chh + gy) + dy;
            String label = k.ellipsize(Fmt.capFirst(v.title), 18, true, 300);
            int idx = reg("openReal", v.id, label, "", x, yy, cw, chh, 20, Node.SCROLL_PAGE);
            if (yy + chh < vTop - 24 || yy > vBot + 24) continue;   // 屏外卡片：保留焦点节点（索引稳定），跳过绘制与封面加载
            cardClipPath.reset();
            cardClipRect.set(x, yy, x + cw, yy + chh);
            cardClipPath.addRoundRect(cardClipRect, 20, 20, Path.Direction.CW);
            k.fillRound(x - 2, yy + 5, cw + 4, chh, 22, 0x40050A0F);
            k.c.save();
            k.c.clipPath(cardClipPath);
            k.fillRound(x, yy, cw, chh, 20, Theme.CARD);
            thumb(v, x, yy, cw, th);              // 16:9 完整封面（不裁切）
            k.line(x, yy + th, x + cw, yy + th, Theme.LINE, 1f);
            // 等级标签按 CEFR 着色：A 青 / B1 琥珀 / B2 橙 / C1 紫
            chip(v.level, x + 12, yy + 10, 26, Theme.levelColor(v.level), Theme.DARK_INK, 14);
            String chsTxt = "真实 · " + k.ellipsize(v.channel, 13, true, cw - 200);
            float cwTxt = k.textW(chsTxt, 13, true) + 20;
            k.fillRound(x + cw - 12 - cwTxt, yy + 10, cwTxt, 26, 13, 0xCC0A1119);
            k.textC(chsTxt, x + cw - 12 - cwTxt / 2f, yy + 23, 13, Theme.INK, true);
            String dur = v.duration;
            float dw = k.textW(dur, 14, true) + 32;
            k.fillRound(x + cw - 12 - dw, yy + th - 38, dw, 26, 8, 0xCC0A1119);
            k.icon("clock", x + cw - 12 - dw + 14, yy + th - 25, 13, Theme.INK);
            k.textL(dur, x + cw - 12 - dw + 24, yy + th - 25, 14, Theme.INK, true);
            // 左下角音频角标：可跟读音频（青）/ 仅字幕练习（琥珀），不遮挡标题与时长
            String abTxt = Shelf.audioBadge(v);
            float abW = k.textW(abTxt, 14, true) + 24;
            k.fillRound(x + 12, yy + th - 38, abW, 26, 8, v.audioPlayable ? 0xE6102E2B : 0xE62A2212);
            k.textC(abTxt, x + 12 + abW / 2f, yy + th - 25, 14, v.audioPlayable ? Theme.TEAL : Theme.AMBER, true);
            k.textEll(Fmt.capFirst(v.title), x + 18, yy + th + 32, 20, Theme.INK, true, cw - 36);
            String sub2 = (spk(v).isEmpty() ? "" : spk(v) + " · ")
                    + v.totalSections + " 节 · " + v.totalSentences + " 句";
            k.textEll(sub2, x + 18, yy + th + 58, 15, Theme.INK2, false, cw - 36);
            int vDone = ui.progress.doneCount(v.id);
            String meta3 = v.wpm + " wpm · " + v.topic + " · " + capLabel(v) + (vDone > 0 ? " · 已练 " + vDone + "/" + v.totalSections : "");
            k.textEll(meta3, x + 18, yy + th + 83, 14.5f, Theme.MUTED, false, cw - 36);
            k.c.restore();
            k.strokeRound(x, yy, cw, chh, 20, Theme.LINE, 1.2f);
            focusIf(idx, x, yy, cw, chh, 20);
        }
        k.c.restore();
        vscroll(1788, vTop, vBot, ui.pageScroll, ui.pageMaxScroll);
        hint("‹↑↓←→› 移动焦点 · 筛选行 ‹←→› 换项 · 卡片 ‹OK› 开练 · ‹返回› 首页（共 " + list.size() + " / " + c.videos.size() + " 门）");
    }

    /**
     * 单行横向滑动的筛选胶囊条：组名在上方，胶囊在下方，只占一行高度——选项再多也不挤压卡片区。
     * 焦点胶囊自动滑入可视区；左右边缘用 ‹ › 提示还有更多选项。屏外胶囊仍注册占位，保证焦点索引稳定。
     */
    private float filterStrip(int fi, String name, String action, String curVal, List<String> values, Model.Corpus c,
                              float x, float y, float w) {
        final float h = 36, gap = 8, fs = 15f;
        int n = values.size();
        float[] ws = new float[n];
        float total = 0;
        for (int i = 0; i < n; i++) {
            ws[i] = k.textW(stripLabel(values.get(i), c, false), fs, false) + 28;
            total += ws[i] + (i > 0 ? gap : 0);
        }
        float minOff = Math.min(0f, w - total);
        float off = Math.max(minOff, Math.min(0f, shelfOff[fi]));
        if (action.equals(prevFocAction)) {
            for (int i = 0; i < n; i++) {
                if (!values.get(i).equals(prevFocData)) continue;
                float cx0 = 0;
                for (int j = 0; j < i; j++) cx0 += ws[j] + gap;
                if (cx0 + off < 0) off = -cx0;
                else if (cx0 + ws[i] + off > w) off = w - cx0 - ws[i];
                off = Math.max(minOff, Math.min(0f, off));
                break;
            }
        }
        shelfOff[fi] = off;
        k.textL(name, x, y + 8, 14, Theme.TEAL, true);
        float sy = y + 20;
        k.c.save();
        k.c.clipRect(x - 6, sy - 8, w + 12, h + 16);
        float cx = x + off;
        for (int i = 0; i < n; i++) {
            String val = values.get(i);
            boolean sel = curVal != null && curVal.equals(val);
            boolean vis = cx + ws[i] > x - 4 && cx < x + w + 4;
            int idx = reg(action, val, name + " " + val, "", cx, sy, ws[i], h, 18, Node.SCROLL_NONE);
            if (vis) {
                k.fillRound(cx, sy, ws[i], h, 18, sel ? 0xFF27435A : Theme.CARD2);
                k.strokeRound(cx, sy, ws[i], h, 18, sel ? Theme.ORANGE : Theme.LINE, sel ? 1.8f : 1f);
                k.textC(stripLabel(val, c, sel), cx + ws[i] / 2f, sy + h / 2f, fs, sel ? Theme.ORANGE : Theme.INK2, sel);
                focusIf(idx, cx, sy, ws[i], h, 18);
            }
            cx += ws[i] + gap;
        }
        k.c.restore();
        if (off < -0.5f) {
            k.fillRound(x - 8, sy + 4, 26, h - 8, 13, 0xE60E1822);
            k.textC("‹", x + 5, sy + h / 2f, 20, Theme.MUTED, true);
        }
        if (off > minOff + 0.5f) {
            k.fillRound(x + w - 18, sy + 4, 26, h - 8, 13, 0xE60E1822);
            k.textC("›", x + w - 5, sy + h / 2f, 20, Theme.MUTED, true);
        }
        return sy + h;
    }

    private static int levelIdx(String lv) {
        for (int i = 0; i < LV6.length; i++) if (LV6[i].equals(lv)) return i;
        return -1;
    }

    /** 字幕类型文案：人工 CC → 「人工 CC 字幕」；自动字幕课程 → 「自动字幕」。 */
    private String capLabel(Model.Video v) {
        String ck = v.captionsKind == null || v.captionsKind.isEmpty() ? "人工 CC" : v.captionsKind;
        return ck.endsWith("字幕") ? ck : ck + " 字幕";
    }

    private String stripLabel(String val, Model.Corpus c, boolean sel) {
        String label = val;
        if (c != null) {
            if (Shelf.ALL.equals(val)) label = val + " " + c.videos.size();
            else label = val + " " + Shelf.levelCount(c, val);
        }
        return label;
    }
}
