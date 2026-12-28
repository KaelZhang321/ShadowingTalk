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

/** MenuModal —— 由 Pages 拆分出的独立浮层绘制类。 */
final class MenuModal extends PageBase {
    MenuModal(Ui ui) { super(ui); }

    void draw() {
        k.fillRound(0, 0, 1920, 1080, 0, 0xE0060B11);
        float px = 540, py = 140, pw = 840, ph = 800; // 140..940
        panel(px, py, pw, ph, 26);
        k.textL("更多功能", px + 40, py + 50, 32, Theme.INK, true);
        k.textR("按「返回」关闭", px + pw - 40, py + 50, 15.5f, Theme.MUTED, false);
        k.textEll("常用按钮保留在主屏：重听 · 播放/暂停 · 跟读评分 · 更多", px + 40, py + 86, 16, Theme.INK2, false, pw - 80);
        k.line(px + 40, py + 104, px + pw - 40, py + 104, Theme.LINE, 1.2f);

        String[][] items = {
                {"cc", "cc", "字幕", "显示 / 隐藏英文原文字幕（盲听与脱稿步默认关闭）", ui.P.cc ? "开" : "关"},
                {"speed", "speed", "语速", "0.8x 慢速精听 / 1.0x 原速，播放中即时生效", String.format(Locale.US, "%.1f", ui.P.speed) + "x"},
                {"word", "search", "选词查词", "进入选词模式：←→ 移动光标，OK 打开单词卡（词根 / 相似词 / 记忆法）", ""},
                {"aiSent", "spark", "AI 讲整句", "整句 5 段解析：句意 · 结构 · 关键词 · 音变 · 节奏建议", ""},
                {"loop", "loop", "复读次数", "调整盲听 / 跟读 / 同步 / 脱稿每步遍数（1–8 遍）与快速预设", ui.loopCfg.total() + " 遍/句"},
                {"quick", "bolt", "快练 3 步", "时间紧时用：盲听 → 同步朗读 → 录音对比（省去跟读 / 难点 / 脱稿）",
                        ui.P.quick ? "快练中" : "七步法"},
                {"voice", "voice", "语音助手", "使用电视麦克风识别语音指令；也可直接点击下方示例指令按钮", "可选"}
        };
        float y = py + 120, rh = 78, gap = 8;
        for (int i = 0; i < items.length; i++) {
            String key = items[i][0], icon = items[i][1], title = items[i][2], desc = items[i][3], val = items[i][4];
            float yy = y + i * (rh + gap);
            int idx = reg("menuItem", key, title, "", px + 40, yy, pw - 80, rh, 18, Node.SCROLL_NONE);
            boolean sel = on(idx);
            k.fillRound(px + 40, yy, pw - 80, rh, 18, sel ? 0xFF1F3448 : Theme.CARD2);
            k.strokeRound(px + 40, yy, pw - 80, rh, 18, sel ? 0xCCFF8B4B : Theme.LINE, sel ? 2f : 1f);
            k.fillRound(px + 56, yy + 19, 40, 40, 12, sel ? T_ORG : Theme.CARD);
            if (!sel) k.strokeRound(px + 56, yy + 19, 40, 40, 12, Theme.LINE, 1f);
            k.icon(icon, px + 76, yy + 39, 20, sel ? Theme.ORANGE : Theme.INK2);
            k.textL(title, px + 110, yy + 32, 24, Theme.INK, true);
            k.textEll(desc, px + 110, yy + 59, 15, Theme.MUTED, false, pw - 360);
            if (!val.isEmpty()) {
                float vw = k.textW(val, 14.5f, true) + 24;
                k.fillRound(px + pw - 62 - vw, yy + 25, vw, 28, 14, sel ? 0x40FF8B4B : T_MUT);
                k.textC(val, px + pw - 62 - vw / 2f, yy + 39, 14.5f, sel ? Theme.ORANGE : Theme.INK2, true);
            }
            focusIf(idx, px + 40, yy, pw - 80, rh, 18);
        }
        float fy = y + items.length * (rh + gap) + 4;
        btnI("back", "menuClose", "", "返回跟读主屏", "返回跟读主屏", px + pw - 40 - 220, fy, 220, 48, true, false, "", Node.SCROLL_NONE, 16, 19);
        k.textL("‹↑↓› 选择 · ‹OK› 执行 · ‹返回› 关闭", px + 40, fy + 28, 15.5f, Theme.MUTED, false);
    }
}
