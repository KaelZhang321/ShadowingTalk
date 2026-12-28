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

/** AiModal —— 由 Pages 拆分出的独立浮层绘制类。 */
final class AiModal extends PageBase {
    AiModal(Ui ui) { super(ui); }

    void draw() {
        k.fillRound(0, 0, 1920, 1080, 0, 0xE0060B11);
        float px = 220, py = 86, pw = 1480, ph = 854; // 86..940
        panel(px, py, pw, ph, 26);
        boolean sent = "sent".equals(ui.aiKind);
        String title = sent ? "AI 解析 · 整句" : "AI 解析 · 单词「" + (ui.wordKey == null ? "" : ui.wordKey) + "」";
        String sub = sent ? "整句 5 段：句意 · 结构 · 关键词 · 音变 · 节奏建议（不评分、不排名）"
                : "单词 6 段：词义与读音 · 词根词缀 · 记忆 · 同根形近 · 原句用法 · 跟读提示";
        k.textEll(title, px + 40, py + 54, 32, Theme.INK, true, 1000);
        k.textEll(sub, px + 40, py + 92, 17, Theme.MUTED, false, 1060);
        String tag = ui.aiShowPrompt ? "提示词 · 可交给 LLM" : ui.aiTag();
        boolean llmOut = !ui.aiShowPrompt && "llm".equals(ui.aiSource) && ui.aiError.isEmpty() && !ui.llmBusy;
        float tw = k.textW(tag, 15, true) + 28;
        k.fillRound(px + pw - 40 - tw, py + 40, tw, 30, 15, llmOut ? T_BG : T_VIO);
        k.textC(tag, px + pw - 40 - tw / 2f, py + 55, 15, llmOut ? Theme.TEAL : Theme.VIOLET, true);
        k.line(px + 40, py + 120, px + pw - 40, py + 120, Theme.LINE, 1.2f);

        float cTop = py + 138, cBot = py + ph - 100;
        float by = py + ph - 82;

        // 按钮（foc=0 → 查看提示词 / 返回解析）
        btnI("prompt", "aiPrompt", "", ui.aiShowPrompt ? "返回解析" : "查看提示词", ui.aiShowPrompt ? "返回解析" : "查看 LLM 提示词", px + 40, by, 300, 54, false, ui.aiShowPrompt, "", Node.SCROLL_NONE, 16, 20);
        btnI("close", "aiCloseAll", "", "关闭解析", "关闭", px + 356, by, 150, 54, true, false, "", Node.SCROLL_NONE, 16, 20);
        k.textR("↑↓ 滚动内容 · ←→ 选按钮 · 返回 关闭", px + pw - 40, by + 27, 15, Theme.MUTED, false);

        boolean llmWait = ui.llmBusy && !ui.aiShowPrompt;
        if ((!ui.aiRevealed && !ui.aiShowPrompt) || llmWait) {
            spinner(960, cTop + 150, 30, Theme.ORANGE);
            if (llmWait) {
                k.textC("LLM 正在生成解析…", 960, cTop + 224, 26, Theme.INK, true);
                k.textEll("经在线服务 /api/ai 代理调用 " + (ui.llmModel.isEmpty() ? "LLM" : ui.llmModel)
                        + " · 失败会自动回退本地模板", 960 - 480, cTop + 270, 17, Theme.MUTED, false, 960);
            } else {
                k.textC("AI 正在解析…", 960, cTop + 224, 26, Theme.INK, true);
                k.textEll("本地模板生成：先按词库 / 句意 / 音变拼装分段讲解，再逐段揭示", 960 - 480, cTop + 270, 17, Theme.MUTED, false, 960);
            }
            ui.aiMaxScroll = 0; ui.aiScroll = 0;
            return;
        }
        if (ui.aiShowPrompt) {
            String pr = ui.aiPrompt();
            k.c.save();
            k.c.clipRect(px + 40, cTop, px + pw - 40, cBot);
            StaticLayout sl = k.layout(pr, (int) (pw - 80), 19, Theme.INK2, false, Kit.MONO, 1.5f, 0);
            k.drawLayout(sl, px + 40, cTop + 2 - ui.aiScroll);
            k.c.restore();
            int maxS = Math.max(0, (int) Math.ceil(sl.getHeight() - (cBot - cTop)) + 10);
            ui.aiMaxScroll = maxS;
            ui.aiScroll = Math.max(0, Math.min(ui.aiScroll, maxS));
            vscroll(px + pw - 26, cTop, cBot, ui.aiScroll, ui.aiMaxScroll);
            if (maxS > 0) k.textR("↑↓ 滚动提示词（" + (ui.aiScroll / 150 + 1) + " 页）", px + pw - 44, cBot + 16, 14, Theme.MUTED, false);
            return;
        }
        List<AiTemplates.Sec> secs = ui.aiSections();
        k.c.save();
        k.c.clipRect(px + 40, cTop, px + pw - 40, cBot);
        float y = cTop + 6 - ui.aiScroll;
        for (AiTemplates.Sec sec : secs) {
            k.fillRound(px + 40, y + 2, 5, 26, 2.5f, Theme.ORANGE);
            k.textL(sec.h, px + 62, y + 15, 24, Theme.ORANGE, true);
            float hb = k.wrap(sec.t, px + 62, y + 36, pw - 80 - 62, 20, Theme.INK2, false, 1.5f, 12);
            y += 36 + hb + 24;
        }
        int contentH = (int) Math.ceil(y + ui.aiScroll - cTop);
        k.c.restore();
        int maxS = Math.max(0, contentH - (int) (cBot - cTop) + 8);
        ui.aiMaxScroll = maxS;
        ui.aiScroll = Math.max(0, Math.min(ui.aiScroll, maxS));
        vscroll(px + pw - 26, cTop, cBot, ui.aiScroll, ui.aiMaxScroll);
        if (maxS > 0) k.textR("↑↓ 滚动解析内容（共 " + secs.size() + " 段）", px + pw - 44, cBot + 14, 14, Theme.MUTED, false);
        String srcNote = llmOut ? ("LLM 生成 · " + (ui.aiModel.isEmpty() ? ui.llmModel : ui.aiModel))
                : (ui.aiError.isEmpty() ? "本地模板生成" : "本地模板 · LLM 失败已回退");
        if (!ui.aiError.isEmpty() && !llmOut) {
            k.textEll("LLM 未返回，已回退本地模板：" + Ui.shortTxt(ui.aiError, 64), px + 44, cBot + 14, 14, Theme.AMBER, false, 860);
        } else if (llmOut) {
            k.textEll("来源：在线服务 /api/ai 代理 · " + ui.llmModel, px + 44, cBot + 14, 14, Theme.TEAL, false, 860);
        }
        if (maxS > 0) k.textR("共 " + secs.size() + " 段 · " + srcNote, px + pw - 44, cBot + 28, 14, Theme.MUTED, false);
        else k.textR("共 " + secs.size() + " 段 · " + srcNote, px + pw - 44, cBot + 14, 14, Theme.MUTED, false);
    }
}
