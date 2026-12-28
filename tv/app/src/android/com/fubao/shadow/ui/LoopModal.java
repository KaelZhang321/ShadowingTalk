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

/** LoopModal —— 由 Pages 拆分出的独立浮层绘制类。 */
final class LoopModal extends PageBase {
    LoopModal(Ui ui) { super(ui); }

    void draw() {
        k.fillRound(0, 0, 1920, 1080, 0, 0xE0060B11);
        float px = 420, py = 110, pw = 1080, ph = 760; // 110..870
        panel(px, py, pw, ph, 26);
        k.textL("复读次数", px + 40, py + 48, 34, Theme.INK, true);
        k.textR("按「返回」关闭", px + pw - 40, py + 48, 16, Theme.MUTED, false);
        k.textL("自定义每步遍数 · 范围 1–8 遍 · 每句共 " + ui.loopCfg.total() + " 遍", px + 40, py + 90, 18, Theme.MUTED, false);

        float ry = py + 120, rh = 74, rg = 8;
        for (int i = 0; i < Steps.LOOP_KEYS.length; i++) {
            String key = Steps.LOOP_KEYS[i];
            float y = ry + i * (rh + rg);
            k.fillRound(px + 40, y, pw - 80, rh, 16, Theme.CARD2);
            k.strokeRound(px + 40, y, pw - 80, rh, 16, Theme.LINE, 1f);
            k.textL(Steps.LOOP_NAMES[i], px + 66, y + 27, 25, Theme.INK, true);
            k.textL(Steps.LOOP_DESC[i], px + 66, y + 53, 15, Theme.MUTED, false);
            float decX = px + 760, incX = px + 930;
            btn("loopDec", key, Steps.LOOP_NAMES[i] + " 减 1 遍", "−", decX, y + 12, 50, 50, false, false, "", Node.SCROLL_NONE, 12, 28);
            int v = ui.loopCfg.get(key);
            k.textC(String.valueOf(v), (decX + 50 + incX) / 2f, y + 37, 34, Theme.ORANGE, true);
            btn("loopInc", key, Steps.LOOP_NAMES[i] + " 加 1 遍", "+", incX, y + 12, 50, 50, false, false, "", Node.SCROLL_NONE, 12, 28);
            k.textR("遍", incX + 50 + 8, y + 37, 15, Theme.MUTED, false);
        }
        float pyy = ry + 4 * (rh + rg) + 14;
        k.textL("快速预设", px + 40, pyy + 6, 20, Theme.INK, true);
        k.textR("当前 " + ui.loopCfg.slash() + " = " + ui.loopCfg.total() + " 遍 / 句", px + pw - 40, pyy + 6, 17, Theme.MUTED, false);
        float gy0 = pyy + 30, gw = (pw - 80 - 14) / 2f, gh = 48;
        for (int i = 0; i < Steps.PRESETS.length; i++) {
            String name = Steps.PRESETS[i][0], csv = Steps.PRESETS[i][1];
            float gx = px + 40 + (i % 2) * (gw + 14), gy = gy0 + (i / 2) * (gh + 10);
            boolean act = ui.loopCfg.csv().equals(csv);
            btn("loopPreset", csv, "预设 " + name, name, gx, gy, gw, gh, false, act, "", Node.SCROLL_NONE, 14, 19);
        }
        float fy = gy0 + 2 * (gh + 10) + 14;
        k.textEll("调整即时生效并保存 · 自动步按新遍数连播，确认步（4/6/7）不计遍数", px + 40, fy + 26, 16, Theme.MUTED, false, 640);
        btnI("check", "loopClose", "", "完成", "完成", px + pw - 40 - 180, fy, 180, 52, true, false, "", Node.SCROLL_NONE, 14, 21);
    }
}
