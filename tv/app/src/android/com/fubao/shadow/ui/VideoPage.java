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

/** VideoPage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class VideoPage extends PageBase {
    VideoPage(Ui ui) { super(ui); }

    void draw() {
        Model.Video v = ui.curVideo;
        if (v == null) { pageLoading(); return; }
        header("视频分段 · 小节地图", Fmt.capFirst(v.title),
                spk(v) + " · " + v.channel + " · " + v.duration + " · " + v.totalSections + " 节 / " + v.totalSentences + " 句",
                "当前 小节 " + (ui.secIdx + 1) + " / " + v.sections.length);

        float lx = 144, lw = 980, top = 190, chh = 104, gap = 12;
        float vTop = 186, vBot = 930;
        int n = v.sections.length;
        ui.vpPage[0] = (int) vTop; ui.vpPage[1] = (int) vBot;
        float contentBottom = top + n * chh + Math.max(0, n - 1) * gap;
        int maxSc = Math.max(0, (int) Math.ceil(contentBottom - vBot + 8));
        ui.pageScroll = Math.max(0, Math.min(ui.pageScroll, maxSc));
        ui.pageMaxScroll = maxSc;
        int dy = -ui.pageScroll;
        k.c.save();
        k.c.clipRect(144, vTop, 1136, vBot);
        for (int i = 0; i < n; i++) {
            Model.Section s = v.sections[i];
            float y = top + i * (chh + gap) + dy;
            int idx = reg("pickSeg", String.valueOf(i), "小节 " + (i + 1) + " " + s.startLabel + "–" + s.endLabel, "", lx, y, lw, chh, 18, Node.SCROLL_PAGE);
            boolean cur = i == ui.secIdx;
            k.fillRound(lx, y, lw, chh, 18, cur ? 0xFF1E3346 : Theme.CARD);
            k.strokeRound(lx, y, lw, chh, 18, cur ? 0x99FF8247 : Theme.LINE, cur ? 2f : 1.2f);
            k.fillRound(lx + 18, y + 24, 56, 56, 14, cur ? 0x33FF8247 : Theme.CARD2);
            k.textC(Fmt.pad2(s.n), lx + 46, y + 52, 24, cur ? Theme.ORANGE : Theme.INK2, true);
            k.textEll(s.startLabel + "–" + s.endLabel + " · " + s.sentenceCount + " 句", lx + 92, y + 32, 25, Theme.INK, true, 560);
            String sub = s.wpm + " wpm · " + s.level + " · " + s.difficulty + " · " + Math.round(s.durationSec) + " 秒"
                    + (s.changes != null && s.changes.length > 0 ? " · 音变 " + s.changes.length + " 类" : "");
            k.textEll(sub, lx + 92, y + 62, 17, Theme.MUTED, false, 620);
            k.textL("OK 开练本节 · 从第 1 句开始", lx + 92, y + 86, 15, Theme.ORANGE, true);
            float rgx = lx + lw - 22;
            if (ui.progress.isDone(v.id, i)) {
                String t = "已完成"; float w = chipW(t, 28, 14);
                chip(t, rgx - w, y + 16, 28, T_BG, Theme.TEAL, 14);
            }
            if (cur) {
                String t = "当前"; float w = chipW(t, 28, 14);
                chip(t, rgx - w, y + 52, 28, T_ORG, Theme.ORANGE, 14);
            }
            focusIf(idx, lx, y, lw, chh, 18);
        }
        k.c.restore();
        vscroll(1134, vTop, vBot, ui.pageScroll, ui.pageMaxScroll);

        // 右侧当前小节面板
        float rx = 1156, rw = 620;
        card(rx, 190, rw, 740, 22);
        float ix = rx + 28, iw = rw - 56;
        float hcx = chip("当前小节 · 第 " + (ui.secIdx + 1) + " 节", ix, 212, 28, T_ORG, Theme.ORANGE, 14) + 10;
        chip(Shelf.audioBadge(v), hcx, 212, 28, v.audioPlayable ? T_BG : T_AMB, v.audioPlayable ? Theme.TEAL : Theme.AMBER, 14);
        float th = k.wrap(Fmt.capFirst(v.title), ix, 252, iw, 25, Theme.INK, true, 1.22f, 2);
        k.textEll(spk(v) + " · " + v.channel, ix, Math.max(252 + th + 20, 340), 18, Theme.INK2, false, iw);
        k.line(ix, 370, ix + iw, 370, Theme.LINE, 1f);
        Model.Section s = ui.curSec;
        if (s != null) {
            float ry = 392;
            String[][] rows = {
                    {"小节时间", s.startLabel + "–" + s.endLabel + " · " + s.sentenceCount + " 句"},
                    {"本节时长", Math.round(s.durationSec) + " 秒"},
                    {"语速 / 分级", s.wpm + " wpm · " + s.level + " · " + s.difficulty},
                    {"全片", v.duration + " · " + v.totalSections + " 节 · " + v.totalSentences + " 句"},
                    {"主题", v.topic + (v.topics != null && v.topics.length > 0 ? " · " + Fmt.join(v.topics, " / ") : "")},
                    {"字幕 / 时间轴", v.captionsKind != null && v.captionsKind.contains("自动") ? "自动字幕（ASR）切句 + 词级时间戳" : "人工 CC 英文 + 自动字幕词级时间戳"}
            };
            for (String[] r : rows) {
                k.textL(r[0], ix, ry, 15, Theme.MUTED, false);
                k.textEll(r[1], ix + 128, ry, 17, Theme.INK2, false, iw - 128);
                ry += 36;
            }
            if (v.restSections != null && v.restSections.length > 0) {
                k.textEll("其余 " + v.restSections.length + " 节为纯音乐 / 无字幕（不在小节地图内）", ix, ry + 6, 15, Theme.MUTED, false, iw);
            }
        }
        if (!v.audioPlayable) {
            // 开练前提示：无可用音频源，字幕/小节结构仍可查看，并提供一键换可播放课程
            k.fillRound(ix, 622, iw, 70, 14, T_AMB);
            k.strokeRound(ix, 622, iw, 70, 14, Theme.alpha(Theme.AMBER, 110), 1f);
            k.textL("暂无可用原声音频 · 仅字幕练习", ix + 18, 648, 16, Theme.AMBER, true);
            k.textEll("云服务器不可达 YouTube，且未映射 B 站音频", ix + 18, 676, 14, Theme.INK2, false, iw - 36);
        }
        btnI("play", "startCurrentSeg", "", "开练这一节 · 第 1 句", "开练这一节 · 第 1 句", ix, 704, iw, 58, true, false, "", Node.SCROLL_NONE, 16, 21);
        btnI("prompt", "openSection", "", "看本节句子清单", "看本节句子清单", ix, 774, iw, 54, false, false, "", Node.SCROLL_NONE, 16, 20);
        if (!v.audioPlayable) {
            btnI("headphones", "switchPlayable", "", "换一门可播放课程", "换一门可播放课程", ix, 842, iw, 56, false, true, "", Node.SCROLL_NONE, 16, 20);
        } else {
            k.textL("OK 开练本节，或先看句子清单再挑句", ix, 858, 15.5f, Theme.MUTED, false);
        }
        hint("‹←→↑↓› 选小节 / 面板按钮 · ‹OK› 开练本节（自动步从第 1 步开播） · ‹返回› 语料册");
    }
}
