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

/** SectionPage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class SectionPage extends PageBase {
    SectionPage(Ui ui) { super(ui); }

    void draw() {
        Model.Video v = ui.curVideo;
        if (v == null || ui.curSec == null) { pageLoading(); return; }
        header("小节句子清单",
                "小节 " + (ui.secIdx + 1) + " / " + v.sections.length + " · " + ui.curSec.startLabel + "–" + ui.curSec.endLabel,
                ui.curSents.length + " 句 · " + ui.curSec.wpm + " wpm · " + ui.curSec.level + " · " + ui.curSec.difficulty + " · " + Math.round(ui.curSec.durationSec) + " 秒",
                Fmt.capFirst(v.title));

        int n = ui.curSents.length;
        float lx = 144, lw = 1632, top = 192, chh = 82, gap = 10;
        float vTop = 186, vBot = 930;
        ui.vpPage[0] = (int) vTop; ui.vpPage[1] = (int) vBot;
        float contentBottom = top + n * chh + Math.max(0, n - 1) * gap;
        int maxSc = Math.max(0, (int) Math.ceil(contentBottom - vBot + 8));
        ui.pageScroll = Math.max(0, Math.min(ui.pageScroll, maxSc));
        ui.pageMaxScroll = maxSc;
        int dy = -ui.pageScroll;
        k.c.save();
        k.c.clipRect(144, vTop, 1776, vBot);
        for (int i = 0; i < n; i++) {
            Model.Sentence s = ui.curSents[i];
            float y = top + i * (chh + gap) + dy;
            int idx = reg("pickSentence", String.valueOf(i), "第 " + (i + 1) + " 句", "", lx, y, lw, chh, 16, Node.SCROLL_PAGE);
            boolean cur = i == ui.P.s;
            k.fillRound(lx, y, lw, chh, 16, cur ? 0xFF1E3346 : Theme.CARD);
            k.strokeRound(lx, y, lw, chh, 16, cur ? 0x99FF8247 : Theme.LINE, cur ? 2f : 1.2f);
            k.fillRound(lx + 16, y + 21, 40, 40, 12, cur ? Theme.ORANGE : Theme.CARD2);
            k.textC(String.valueOf(i + 1), lx + 36, y + 41, 18, cur ? Theme.DARK_INK : Theme.INK2, true);
            k.textEll(s.text, lx + 76, y + chh / 2f, 22, cur ? Theme.INK : Theme.INK2, cur, lw - 76 - 330);
            String meta = Fmt.fmtSec(s.startMs / 1000) + "–" + Fmt.fmtSec(s.endMs / 1000) + " · "
                    + String.format(Locale.US, "%.1f", s.durMs / 1000.0) + "s · " + s.words.length + " 词"
                    + (s.changes != null && s.changes.length > 0 ? " · 音变 " + s.changes.length : "")
                    + (s.chunks != null && s.chunks.length > 0 ? " · 词块 " + s.chunks.length : "");
            k.textR(meta, lx + lw - 24, y + chh / 2f, 15, Theme.MUTED, false);
            focusIf(idx, lx, y, lw, chh, 16);
        }
        k.c.restore();
        vscroll(1784, vTop, vBot, ui.pageScroll, ui.pageMaxScroll);
        hint("‹↑↓› 移动焦点（列表自动滚动） · ‹OK› 从该句开练（第 1 步） · ‹返回› 小节地图");
    }
}
