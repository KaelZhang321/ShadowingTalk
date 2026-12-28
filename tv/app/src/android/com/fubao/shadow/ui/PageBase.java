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

/**
 * 页面共享绘制基类：持有 1920×1080 布局常量、节点对象池、焦点环、按钮/卡片/标题/键帽提示等通用部件。
 * 每个屏幕类独立继承本类；一帧只绘制一个屏幕（浮层打开时底层屏幕关闭节点注册，仅绘制背景）。
 */
class PageBase {
    protected final Ui ui;
    protected final Kit k;

    protected static final int L = 144, R = 1776;

    protected static final float CT = 192, CB = 930;

    protected static final int T_BG = 0x2E45D6C3, T_ORG = 0x2EFF8B4B, T_VIO = 0x2EB39DFF,
            T_AMB = 0x2EFFC65C, T_RED = 0x2EFF6E6A, T_MUT = 0xFF223242;

    protected boolean regEnabled = true;

    protected final int[] recBars = new int[64];

    protected long recLastSample = 0;

    protected boolean recWas = false;

    protected final Path cardClipPath = new Path();

    protected final RectF cardClipRect = new RectF();

    protected final android.graphics.Rect bmSrc = new android.graphics.Rect();

    protected final android.graphics.Rect bmDst = new android.graphics.Rect();

    protected final RectF bmDstF = new RectF();

    protected final List<Node> nodePool = new ArrayList<Node>();

    protected int nodePoolIdx = 0;

    /** 左侧筛选各组的横向滑动偏移（来源 / 分级 / 时长 / 主题）：焦点移动时把焦点胶囊滑入可视区。 */
    protected final float[] shelfOff = new float[4];

    /** 上一帧焦点节点的 action / data（draw 开头记录），供滑动筛选条定位焦点胶囊。 */
    protected String prevFocAction = "", prevFocData = "";

    protected static final String[] LV6 = {"A1", "A2", "B1", "B2", "C1", "C2"};

    protected PageBase(Ui ui) {
        this.ui = ui;
        this.k = ui.kit;
    }

    /** 每帧开始绘制某个屏幕前准备节点注册状态；节点列表的清理由 Pages 协调器统一完成。 */
    void prepare(boolean regOn) {
        nodePoolIdx = 0;
        regEnabled = regOn;
    }

    protected void sampleRec() {
        boolean running = ui.P.recording && ui.recorder.isRunning();
        if (running) {
            long t = Ui.now();
            if (t - recLastSample >= 50) {
                recLastSample = t;
                System.arraycopy(recBars, 1, recBars, 0, recBars.length - 1);
                recBars[recBars.length - 1] = ui.recorder.level();
            }
            recWas = true;
        } else if (recWas) {
            Arrays.fill(recBars, 0);
            recWas = false;
        }
    }

    protected void bg() {
        // 墨蓝纵向渐变 + 左上薄荷 / 右下暖橙氛围光 + 底部轻暗角（重心落在内容区，边缘不抢焦点）
        k.gradRound(0, 0, 1920, 1080, 0, Theme.BG, Theme.BG2, false);
        k.gradRound(0, 0, 1920, 780, 0, 0x1A45D6C3, 0x0045D6C3, false);
        k.gradRound(0, 320, 1920, 760, 0, 0x00FF8B4B, 0x14FF8B4B, false);
        k.gradRound(0, 900, 1920, 180, 0, 0x0005090D, 0x6605090D, false);
    }

    protected int reg(String action, String data, String label, String group, float x, float y, float w, float h, float rad, int scroll) {
        if (!regEnabled) return -1;
        Node n;
        if (nodePoolIdx < nodePool.size()) {
            n = nodePool.get(nodePoolIdx);
        } else {
            n = new Node();
            nodePool.add(n);
        }
        nodePoolIdx++;
        n.action = action; n.data = data == null ? "" : data; n.label = label == null ? "" : label;
        n.group = group == null ? "" : group;
        n.set(x, y, w, h, rad);
        n.scroll = scroll;
        ui.nodes.add(n);
        return ui.nodes.size() - 1;
    }

    protected boolean on(int i) { return i >= 0 && i == ui.foc && i < ui.nodes.size(); }

    protected void focusIf(int i, float x, float y, float w, float h, float rad) {
        if (on(i)) k.focusRing(x, y, w, h, rad);
    }

    protected int btn(String action, String data, String label, String text, float x, float y, float w, float h,
                    boolean primary, boolean active, String group, int scroll, float rad, float fs) {
        return btnI(null, action, data, label, text, x, y, w, h, primary, active, group, scroll, rad, fs);
    }

    /** 带图标按钮：图标在文字左侧、整体水平居中；主按钮用深色图标，其余用浅色。 */
    protected int btnI(String icon, String action, String data, String label, String text, float x, float y, float w, float h,
                     boolean primary, boolean active, String group, int scroll, float rad, float fs) {
        int i = reg(action, data, label, group, x, y, w, h, rad, scroll);
        k.buttonBg(x, y, w, h, primary, active, rad);
        int fg = primary ? Theme.DARK_INK : Theme.INK;
        float isz = fs * 1.12f;
        float iconW = icon == null ? 0 : isz;
        float gap = icon == null ? 0 : Math.max(6f, fs * 0.36f);
        float maxT = w - 22 - iconW - gap;
        String tt = text;
        if (k.textW(tt, fs, true) > maxT) tt = k.ellipsize(tt, fs, true, maxT);
        float tw = k.textW(tt, fs, true);
        float total = iconW + gap + tw;
        float tx = x + (w - total) / 2f;
        if (icon != null) {
            k.icon(icon, tx + iconW / 2f, y + h / 2f - 0.5f, isz, fg);
            tx += iconW + gap;
        }
        k.textL(tt, tx, y + h / 2f - 0.5f, fs, fg, true);
        if (on(i)) k.focusRing(x, y, w, h, rad);
        return i;
    }

    protected float chip(String text, float x, float y, float h, int bg, int fg, float fs) {
        return k.tag(text, x, y, h, fs, bg, fg, true);
    }

    protected float chipW(String text, float h, float fs) {
        return k.textW(text, fs, true) + h * 0.9f;
    }

    protected void card(float x, float y, float w, float h, float rad) {
        k.shadowDown(x, y, w, h, rad);
        k.gradRound(x, y, w, h, rad, 0xFF172430, 0xFF131E29, false);
        k.strokeRound(x, y, w, h, rad, Theme.LINE, 1.2f);
        k.strokeRound(x + 1.2f, y + 1.2f, w - 2.4f, h - 2.4f, rad - 1.2f, 0x14FFFFFF, 1f);
    }

    /** 浮层面板底：外投影 + 纵向渐变 + 亮边，统一单词卡 / AI / 复读 / 更多 / 语音 五个浮层。 */
    protected void panel(float x, float y, float w, float h, float rad) {
        k.fillRound(x - 10, y + 16, w + 20, h, rad + 10, 0x6605090D);
        k.fillRound(x - 4, y + 7, w + 8, h, rad + 4, 0x9905090D);
        k.gradRound(x, y, w, h, rad, 0xFF1B2A39, 0xFF131F2B, false);
        k.strokeRound(x, y, w, h, rad, 0xFF3E556B, 1.6f);
        k.strokeRound(x + 1.5f, y + 1.5f, w - 3, h - 3, rad - 1.5f, 0x1EFFFFFF, 1f);
    }

    protected int cardNode(String action, String data, String label, float x, float y, float w, float h, float rad, int scroll) {
        int i = reg(action, data, label, "", x, y, w, h, rad, scroll);
        card(x, y, w, h, rad);
        if (on(i)) k.focusRing(x, y, w, h, rad);
        return i;
    }

    protected void header(String eyebrow, String title, String sub, String right) {
        // 电视 10-foot 页眉：左侧橙色竖条 + 16px 眉题 + 38px 大标题 + 18px 副标题 + 右侧状态
        k.fillRound(L, 86, 6, 66, 3, Theme.ORANGE);
        k.textEll(eyebrow, L + 20, 97, 16, Theme.TEAL, true, 1360);
        k.textEll(title, L + 20, 132, 38, Theme.INK, true, 1150);
        if (sub != null && !sub.isEmpty()) k.textEll(sub, L + 20, 172, 18, Theme.INK2, false, 1210);
        if (right != null && !right.isEmpty()) {
            String rs = k.ellipsize(right, 18, true, 480);
            k.textR(rs, R, 140, 18, Theme.INK2, true);
        }
        k.line(L, 187, R, 187, Theme.LINE, 1.2f);
    }

    /**
     * 底部操作提示条：‹…› 内是遥控器按键，画成键帽；其余为说明文字。
     * 例：hint("‹←→↑↓› 移动焦点 · ‹OK› 进入 · ‹返回› 回退")。整条居中并带半透明底，不压内容。
     */
    protected void hint(String t) {
        if (t == null || t.isEmpty()) return;
        final float fsT = 18f, fsK = 14.5f, kh = 27f, cy = 978f;
        java.util.List<String> runs = new java.util.ArrayList<String>();
        java.util.List<Boolean> isKey = new java.util.ArrayList<Boolean>();
        String[] seg = t.split("‹", -1);
        for (int i = 0; i < seg.length; i++) {
            String s = seg[i];
            if (i == 0) {
                if (!s.trim().isEmpty()) { runs.add(s.trim()); isKey.add(false); }
                continue;
            }
            int e = s.indexOf('›');
            if (e < 0) {
                if (!s.trim().isEmpty()) { runs.add(s.trim()); isKey.add(false); }
                continue;
            }
            String key = s.substring(0, e).trim();
            if (!key.isEmpty()) { runs.add(key); isKey.add(true); }
            String rest = s.substring(e + 1).trim();
            if (!rest.isEmpty()) { runs.add(rest); isKey.add(false); }
        }
        if (runs.isEmpty()) return;
        int n = runs.size();
        float[] ws = new float[n], gaps = new float[n];
        float total = 0;
        for (int i = 0; i < n; i++) {
            boolean key = isKey.get(i);
            ws[i] = key ? k.keycapWidth(runs.get(i), kh, fsK) : k.textW(runs.get(i), fsT, false);
            gaps[i] = i == 0 ? 0 : ((key || isKey.get(i - 1)) ? 8f : 0f);
            total += gaps[i] + ws[i];
        }
        float maxW = 1740f;
        float scale = total > maxW ? maxW / total : 1f;
        float barW = total * scale + 64f;
        k.fillRound(960 - barW / 2f, cy - 23, barW, 46, 23, 0xC20A1119);
        k.strokeRound(960 - barW / 2f, cy - 23, barW, 46, 23, 0x3A3E556B, 1f);
        k.c.save();
        if (scale < 1f) {
            k.c.translate(960, cy);
            k.c.scale(scale, scale);
            k.c.translate(-960, -cy);
        }
        float x = 960 - total / 2f;
        for (int i = 0; i < n; i++) {
            x += gaps[i];
            if (isKey.get(i)) k.keycap(runs.get(i), x, cy, kh, fsK, 0xFF2A3E52, 0xFFF2F6FA);
            else k.textL(runs.get(i), x, cy, fsT, 0xFFC2CFDB, false);
            x += ws[i];
        }
        k.c.restore();
    }

    protected void spinner(float cx, float cy, float rad, int color) {
        k.p.setStyle(Paint.Style.STROKE);
        k.p.setColor(color);
        k.p.setStrokeWidth(5f);
        k.p.setShader(null);
        k.p.setStrokeCap(Paint.Cap.ROUND);
        float start = (Ui.now() % 1000) * 0.36f;
        k.c.drawArc(new RectF(cx - rad, cy - rad, cx + rad, cy + rad), start, 260, false, k.p);
        k.p.setStrokeCap(Paint.Cap.BUTT);
        k.p.setStyle(Paint.Style.FILL);
    }

    protected void vscroll(float x, float top, float bot, int scroll, int max) {
        if (max <= 0) return;
        float h = bot - top;
        k.fillRound(x, top, 5, h, 2.5f, 0x442C3D4C);
        float th = Math.max(40f, h * h / (h + max));
        float ty = top + (h - th) * Math.max(0f, Math.min(1f, scroll / (float) max));
        k.fillRound(x, ty, 5, th, 2.5f, 0xCCFF8247);
    }

    protected void drawToast() {
        if (ui.toastMsg == null) return;
        String msg = ui.toastMsg;
        float w = Math.min(1520f, k.textW(msg, 22, true) + 68);
        float x = (1920 - w) / 2f, y = 898, h = 54;
        k.fillRound(x, y, w, h, 18, 0xEE0B1118);
        k.strokeRound(x, y, w, h, 18, 0xFF3A4A57, 1.5f);
        k.textEll(msg, x + 34, y + 27, 22, 0xFFF2F6FA, true, w - 68);
    }

    protected void drawBusy() {
        k.fillRound(0, 0, 1920, 1080, 0, 0xCC0B1118);
        float w = 920, h = 226, x = (1920 - w) / 2f, y = 406;
        k.fillRound(x, y, w, h, 24, Theme.CARD);
        k.strokeRound(x, y, w, h, 24, 0xFF3A4C5E, 1.5f);
        spinner(x + 74, y + 74, 24, Theme.ORANGE);
        k.textEll(ui.busyMsg, x + 118, y + 74, 28, Theme.INK, true, w - 150);
        k.textEll(ui.busySub, x + 48, y + 138, 18, Theme.MUTED, false, w - 96);
        int dots = (int) ((Ui.now() / 260) % 4);
        StringBuilder b = new StringBuilder("请稍候 ");
        for (int i = 0; i < dots; i++) b.append('.');
        k.textL(b.toString(), x + 48, y + 180, 18, Theme.MUTED, false);
    }

    /** 完整展示封面（contain 不裁切）：16:9 缩略图在 16:9 区域正好铺满，比例不同的仅在边缘留底色。 */
    protected void thumb(Model.Video v, float x, float y, float w, float h) {
        Bitmap bm = ui.thumbs.get(v.id, v.thumbnail, new Runnable() {
            @Override public void run() { ui.host.invalidate(); }
        });
        if (bm != null && bm.getWidth() > 0 && bm.getHeight() > 0) {
            float sa = bm.getWidth() / (float) bm.getHeight(), da = w / h;
            float dw, dh;
            if (sa > da) { dw = w; dh = w / sa; } else { dh = h; dw = h * sa; }
            float dx = x + (w - dw) / 2f, dy = y + (h - dh) / 2f;
            k.p.setStyle(Paint.Style.FILL); k.p.setShader(null); k.p.setColor(0xFF16222E);
            k.c.drawRect(x, y, x + w, y + h, k.p);
            k.p.setColor(0xFFFFFFFF);
            bmSrc.set(0, 0, bm.getWidth(), bm.getHeight());
            bmDstF.set(dx, dy, dx + dw, dy + dh);
            bmDstF.roundOut(bmDst);
            k.c.drawBitmap(bm, bmSrc, bmDst, k.p);
        } else {
            // 无可达封面时的本地矢量占位：品牌渐变 + 播放图标 + 频道名（不使用 Unicode 符号冒充图标）
            k.gradRound(x, y, w, h, 0, 0xFF2B3E52, 0xFF1B2A3A, true);
            float isz = Math.min(40f, h * 0.28f);
            k.fillCircle(x + w / 2f, y + h * 0.40f, isz * 0.88f, 0x33FFFFFF);
            k.icon("play", x + w / 2f, y + h * 0.40f, isz * 0.95f, Theme.TEAL);
            k.textC(ui.kit.ellipsize(v.channel, Math.min(24f, h * 0.19f), true, w - 48), x + w / 2f, y + h * 0.74f, Math.min(24f, h * 0.19f), 0xCCFFFFFF, true);
        }
    }

    protected void pageLoading() {
        if (ui.loadFailed) {
            float cx = 960;
            k.textC("无法连接在线数据服务", cx, 360, 42, Theme.INK, true);
            String target = ui.api.base().isEmpty() ? "自动发现（UDP 8766）" : ui.api.base();
            k.textC("GET " + target + "/api/catalog", cx, 422, 22, Theme.MUTED, false);
            k.textEll("错误：" + ui.loadErr, cx - 700, 466, 21, Theme.RED, false, 1400);
            boolean prev = regEnabled;
            regEnabled = true;
            float bx = cx - 140, by = 520;
            int i = reg("retry", "", "重新扫描并重试", "", bx, by, 280, 60, 16, Node.SCROLL_NONE);
            k.buttonBg(bx, by, 280, 60, true, false, 16);
            k.textC("重新扫描并重试", cx, by + 30, 22, Theme.DARK_INK, true);
            focusIf(i, bx, by, 280, 60, 16);
            regEnabled = prev;
            int j = reg("baseCloud", "", "恢复内置云端地址", "", bx + 320, by, 280, 60, 16, Node.SCROLL_NONE);
            k.buttonBg(bx + 320, by, 280, 60, false, false, 16);
            k.textC("恢复内置云端地址", cx + 180, by + 30, 20, Theme.INK, true);
            focusIf(j, bx + 320, by, 280, 60, 16);
            k.textC("已自动尝试局域网发现（UDP 8766）与内置云端服务；请确认云服务器 shadowing-tv.service 已运行且 TCP 8765 已放行", cx, 640, 19, Theme.MUTED, false);
            k.textC("‹←→› 切换重试 / 恢复云端地址 · ‹OK› 执行 · 无需电脑或 adb", cx, 680, 18, Theme.MUTED, false);
        } else {
            float cx = 960;
            spinner(cx, 420, 34, Theme.ORANGE);
            k.textC("正在连接在线数据服务…", cx, 512, 30, Theme.INK, true);
            String loadingDetail = ui.api.base().isEmpty()
                    ? "自动发现同网段在线服务（UDP 8766）…"
                    : "GET " + ui.api.base() + "/api/catalog · 首次抓取字幕需要一些时间";
            k.textEll(loadingDetail, cx - 760, 560, 20, Theme.MUTED, false, 1520);
            k.textC("客户端不保存任何视频 / 音频 / 字幕文件，全部运行期在线获取", cx, 600, 18, Theme.MUTED, false);
        }
    }

    /** 主讲 / 主题行：精选课程显示讲者；同步课程讲者即频道，改显示主题，避免与频道标签重复。 */
    protected static String spk(Model.Video v) {
        if (v.speaker == null || v.speaker.isEmpty() || v.speaker.equals(v.channel)) return v.topic == null ? "" : v.topic;
        return v.speaker;
    }
}
