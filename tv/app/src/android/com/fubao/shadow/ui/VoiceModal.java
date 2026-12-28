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

/** VoiceModal —— 由 Pages 拆分出的独立浮层绘制类。 */
final class VoiceModal extends PageBase {
    VoiceModal(Ui ui) { super(ui); }

    private final List<float[]> exPositions = new ArrayList<float[]>();
    private final List<String> exTexts = new ArrayList<String>();

    void draw() {
        exPositions.clear();
        exTexts.clear();
        k.fillRound(0, 0, 1920, 1080, 0, 0xE0060B11);
        float px = 340, py = 110, pw = 1240, ph = 850;
        panel(px, py, pw, ph, 26);
        k.textL("语音助手 · 可语音也可点选指令", px + 44, py + 52, 32, Theme.INK, true);
        k.textR("按「返回」关闭", px + pw - 44, py + 52, 15, Theme.MUTED, false);
        k.textEll("支持电视系统语音识别，也可直接点击下方「示例指令」按钮执行（没有语音键/麦克风同样可用）",
                px + 44, py + 90, 17, Theme.MUTED, false, pw - 88);
        k.line(px + 44, py + 110, px + pw - 44, py + 110, Theme.LINE, 1.2f);

        float sx = px + 44, sy = py + 132, sw = pw - 88, sh = 216;
        k.fillRound(sx, sy, sw, sh, 20, 0xFF101B25);
        k.strokeRound(sx, sy, sw, sh, 20, Theme.LINE, 1f);
        if (ui.voiceListening) {
            spinner(sx + 70, sy + 74, 24, Theme.ORANGE);
            k.textL("正在听… 请对着电视麦克风说话", sx + 116, sy + 82, 25, Theme.INK, true);
            String pv = ui.voicePartial == null ? "" : ui.voicePartial;
            if (!pv.isEmpty()) k.textEll("“" + pv + "”", sx + 44, sy + 144, 24, Theme.ORANGE, true, sw - 88);
            else k.textEll("例如：跟读评分 / 重听原句 / 下一句 / 解释整句", sx + 44, sy + 144, 20, Theme.MUTED, false, sw - 88);
            k.textEll("也可以直接按方向键选择下方示例指令或底部按钮", sx + 44, sy + 190, 15, Theme.MUTED, false, sw - 88);
        } else if (ui.voiceErr != null && !ui.voiceErr.isEmpty()) {
            k.textL("未识别 / 未执行", sx + 44, sy + 50, 22, Theme.RED, true);
            k.textEll(ui.voiceErr, sx + 44, sy + 90, 21, Theme.INK, true, sw - 88);
            String say = ui.voiceSay != null && !ui.voiceSay.isEmpty() ? ui.voiceSay
                    : "可以重新听，或点选下方示例指令。";
            k.wrap(say, sx + 44, sy + 120, sw - 88, 17, Theme.INK2, false, 1.42f, 2);
        } else if (ui.voiceText != null && !ui.voiceText.isEmpty()) {
            k.textL("已执行指令", sx + 44, sy + 46, 18, Theme.TEAL, true);
            k.textEll("“" + ui.voiceText + "”", sx + 44, sy + 90, 30, Theme.INK, true, sw - 88);
            k.wrap(ui.voiceSay != null && !ui.voiceSay.isEmpty() ? ui.voiceSay : "已执行",
                    sx + 44, sy + 128, sw - 88, 17, Theme.INK2, false, 1.42f, 2);
        } else {
            k.textL("准备就绪 · 说一句话，或直接点选下方指令", sx + 44, sy + 56, 23, Theme.INK, true);
            k.wrap("示例：跟读评分、重听原句、下一句、上一句、解释整句、查词 abandon、打开字幕、语速慢一点、复读次数、回首页、生词本。",
                    sx + 44, sy + 88, sw - 88, 18, Theme.INK2, false, 1.45f, 3);
        }

        float ey = sy + sh + 24;
        k.textL("示例指令（点选即执行）", px + 44, ey + 12, 15, Theme.TEAL, true);
        float x = px + 44, y = ey + 24, hh = 40;
        for (String ex : VoiceCommands.EXAMPLES) {
            float w = k.textW(ex, 17, true) + 36;
            if (x + w > px + pw - 44 && x > px + 44) { x = px + 44; y += hh + 10; }
            exPositions.add(new float[]{x, y, w, hh});
            exTexts.add(ex);
            x += w + 10;
        }
        int infoY = (int) (y + hh + 24);

        // 先注册底部 3 个主按钮（节点 0/1/2，默认焦点仍在「重新听」），再画示例按钮节点（3..）
        float by = py + ph - 80;
        btnI("mic", "voiceRetry", "", "重新听", ui.voiceListening ? "正在听… 点我重听" : "重新听", px + 44, by, 340, 52, true, false, "", Node.SCROLL_NONE, 16, 19);
        btnI("tv", "voiceSystem", "", "交给电视助手", "交给电视助手", px + 400, by, 360, 52, false, false, "", Node.SCROLL_NONE, 16, 19);
        btnI("close", "voiceClose", "", "关闭语音浮层", "关闭", px + pw - 44 - 170, by, 170, 52, false, false, "", Node.SCROLL_NONE, 16, 19);

        for (int i = 0; i < exPositions.size(); i++) {
            float[] p = exPositions.get(i);
            btn("voiceExample", exTexts.get(i), "执行指令 " + exTexts.get(i), exTexts.get(i), p[0], p[1], p[2], p[3],
                    false, false, "", Node.SCROLL_NONE, 20, 16);
        }
        k.textEll("提示：语音识别在电视本机完成，不上传文字；若系统不支持中文听写会自动用默认语言重试一次。",
                px + 44, infoY + 12, 13.5f, Theme.MUTED, false, pw - 88);
    }
}
