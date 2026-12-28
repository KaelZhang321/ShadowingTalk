package com.fubao.shadow.ui;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.text.StaticLayout;
import com.fubao.shadow.core.ServerIp;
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

/** ServerSetupModal —— 由 Pages 拆分出的独立浮层绘制类。 */
final class ServerSetupModal extends PageBase {
    ServerSetupModal(Ui ui) { super(ui); }

    void draw() {
        k.fillRound(0, 0, 1920, 1080, 0, 0xE0060B11);
        if (ui.serverSetupEditing) { drawKeypad(); return; }
        float px = 320, py = 120, pw = 1280, ph = 840;
        panel(px, py, pw, ph, 26);
        k.textL("服务地址配置", px + 40, py + 48, 34, Theme.INK, true);
        k.textR("按「返回」关闭", px + pw - 40, py + 48, 16, Theme.MUTED, false);
        k.textL("只需方向键与 OK 即可切换；切换后自动校验 /api/health 并重新加载课程目录。",
                px + 40, py + 92, 18, Theme.MUTED, false);

        k.fillRound(px + 40, py + 128, pw - 80, 110, 16, Theme.CARD2);
        k.strokeRound(px + 40, py + 128, pw - 80, 110, 16, Theme.LINE, 1f);
        String src = "lan".equals(ui.api.baseSource()) ? "局域网发现"
                : "manual".equals(ui.api.baseSource()) ? "手动配置" : "内置云端默认";
        k.textL("当前服务 · " + src, px + 66, py + 152, 16, Theme.TEAL, true);
        k.textEll(ui.api.base(), px + 66, py + 186, 28, Theme.INK, true, pw - 140);
        if (ui.serverSetupMsg != null && !ui.serverSetupMsg.isEmpty()) {
            k.textEll(ui.serverSetupMsg, px + 40, py + 254, 17, Theme.ORANGE, false, pw - 80);
        }

        float by = py + 296;
        boolean cloud = "cloud".equals(ui.api.baseSource());
        btnI("check", "baseCloud", "", "使用内置云端地址", "使用内置云端地址",
                px + 40, by, pw - 80, 76, true, cloud, "", Node.SCROLL_NONE, 18, 24); // 节点 0
        btnI("search", "baseScan", "", "自动扫描局域网（UDP 8766）", "自动扫描局域网服务",
                px + 40, by + 96, pw - 80, 76, false, false, "", Node.SCROLL_NONE, 18, 24); // 节点 1
        btnI("gear", "baseEdit", "", "手动输入服务器 IP（屏幕键盘）", "手动输入服务器 IP（屏幕键盘）",
                px + 40, by + 192, pw - 80, 76, false, false, "", Node.SCROLL_NONE, 18, 24); // 节点 2
        k.textL("失效或连不上的手动地址会自动清除并回退内置云端；默认端口为 8765。",
                px + 40, by + 304, 16, Theme.MUTED, false);
        hint("‹↑↓› 选择方式 · ‹OK› 确认 · ‹返回› 关闭");
    }

    /** 全屏幕键盘 IP 输入：3×4 数字/点键盘 + 右侧 4 个动作按钮，纯方向键 + OK 可完成任意输入与保存。 */
    private void drawKeypad() {
        float px = 300, py = 96, pw = 1320, ph = 888;
        panel(px, py, pw, ph, 26);
        k.textL("手动输入服务器 IP", px + 44, py + 48, 32, Theme.INK, true);
        k.textR("端口固定 8765 · 按「返回」取消输入", px + pw - 44, py + 48, 16, Theme.MUTED, false);

        float lx = px + 44;
        k.textL("当前输入（IPv4）", lx, py + 98, 18, Theme.TEAL, true);
        k.fillRound(lx, py + 116, 500, 86, 16, Theme.CARD2);
        k.strokeRound(lx, py + 116, 500, 86, 16, Theme.TEAL, 2f);
        String cur = ui.serverSetupInput == null ? "" : ui.serverSetupInput;
        k.textEll(cur.isEmpty() ? "点下方按键输入数字" : cur, lx + 22, py + 159, 34, cur.isEmpty() ? Theme.MUTED : Theme.INK, true, 456);

        String previewUrl = ServerIp.toBaseUrl(cur);
        k.textL("目标地址：" + (previewUrl != null ? previewUrl : "待补全完整 IP（4 段数字）"), lx, py + 232, 18,
                previewUrl != null ? Theme.TEAL : Theme.AMBER, true);
        if (ui.serverSetupMsg != null && !ui.serverSetupMsg.isEmpty()) {
            k.textEll(ui.serverSetupMsg, lx, py + 266, 17, Theme.ORANGE, false, 560);
        } else {
            k.textL("可输入任意 IP，或点右侧「填入示例」后修改。", lx, py + 266, 16, Theme.MUTED, false);
        }

        // 3×4 键盘网格（节点 0..11，固定顺序保证重复按 OK 焦点不跳）
        String[][] keys = {
                {"1", "1"}, {"2", "2"}, {"3", "3"},
                {"4", "4"}, {"5", "5"}, {"6", "6"},
                {"7", "7"}, {"8", "8"}, {"9", "9"},
                {".", "."}, {"0", "0"}, {"back", "⌫"}
        };
        float kw = 136, kh = 64, gx = 14, gy = 12, ky = py + 296;
        for (int i = 0; i < keys.length; i++) {
            int col = i % 3, row = i / 3;
            float x = lx + col * (kw + gx), y = ky + row * (kh + gy);
            btn("srvKey", keys[i][0], "按键 " + keys[i][1], keys[i][1], x, y, kw, kh,
                    false, false, "", Node.SCROLL_NONE, 14, keys[i][0].equals("back") ? 22 : 26);
        }

        // 右侧 4 个动作按钮（节点 12..15，与键盘 4 行纵向对齐便于左右切换）
        float ax = lx + 600, aw = pw - (ax - px) - 44;
        btn("srvKey", "example", "填入云端示例地址", "填入云端示例 " + ServerIp.EXAMPLE_IP, ax, ky, aw, 60,
                false, false, "", Node.SCROLL_NONE, 14, 20); // 节点 12
        btnI("check", "baseCommit", "", "保存并校验连接", "保存并校验连接", ax, ky + 74, aw, 60,
                true, false, "", Node.SCROLL_NONE, 14, 21); // 节点 13
        btn("srvKey", "clear", "清空全部输入", "清空全部输入", ax, ky + 148, aw, 60,
                false, false, "", Node.SCROLL_NONE, 14, 20); // 节点 14
        btn("baseCancelEdit", "", "取消输入返回上级", "取消输入（返回上级）", ax, ky + 222, aw, 60,
                false, false, "", Node.SCROLL_NONE, 14, 20); // 节点 15

        hint("‹↑↓←→› 选按键 · ‹OK› 输入/执行 · ‹返回› 取消输入");
    }
}
