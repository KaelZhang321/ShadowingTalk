package com.fubao.shadow.core;

import java.util.ArrayList;
import java.util.List;
import org.junit.Test;
import static org.junit.Assert.*;

public class SpatialFocusTest {
    private static final class Builder {
        final List<Float> v = new ArrayList<Float>();
        final List<String> g = new ArrayList<String>();
        final List<String> a = new ArrayList<String>();
        int add(float x, float y, float w, float h, String action, String group) {
            v.add(x); v.add(y); v.add(w); v.add(h);
            a.add(action); g.add(group == null ? "" : group);
            return a.size() - 1;
        }
        int n() { return a.size(); }
        float[] rects() {
            float[] r = new float[v.size()];
            for (int i = 0; i < v.size(); i++) r[i] = v.get(i);
            return r;
        }
        String[] gs() { return g.toArray(new String[0]); }
        String[] as() { return a.toArray(new String[0]); }
        int go(int from, String dir) { return SpatialFocus.findNearest(n(), rects(), gs(), as(), from, dir); }
    }

    @Test
    public void homeQuickCardsAlignWithBottomButtons() {
        Builder b = new Builder();
        // 4 张快捷卡 y=592..824，下面 4 个对齐按钮 y=842..894（同宽 393、间距 20）
        for (int i = 0; i < 4; i++) b.add(144 + i * 413, 592, 393, 232, "card" + i, "");
        for (int i = 0; i < 4; i++) b.add(144 + i * 413, 842, 393, 52, "btn" + i, "");
        for (int i = 0; i < 4; i++) {
            assertEquals("Down from card " + i + " -> aligned button " + i, 4 + i, b.go(i, "down"));
            assertEquals("Up from button " + i + " -> aligned card " + i, i, b.go(4 + i, "up"));
        }
    }

    @Test
    public void verticalMenuMovesOneItemAtATime() {
        Builder b = new Builder();
        for (int i = 0; i < 7; i++) b.add(580, 260 + i * 86, 760, 78, "menuItem", "");
        b.add(580, 885, 760, 44, "menuClose", "");
        assertEquals(1, b.go(0, "down"));
        assertEquals(2, b.go(1, "down"));
        assertEquals(6, b.go(5, "down"));
        assertEquals(7, b.go(6, "down"));
        assertEquals(0, b.go(1, "up"));
    }

    @Test
    public void aiModalBottomButtonsLeftRightAndNoVerticalNeighbor() {
        Builder b = new Builder();
        // 底部两个并排按钮：上下没有同列按钮（应由调用方滚动内容），左右切换按钮
        int prompt = b.add(260, 858, 300, 54, "aiPrompt", "");
        int close = b.add(576, 858, 150, 54, "aiCloseAll", "");
        assertEquals(close, b.go(prompt, "right"));
        assertEquals(prompt, b.go(close, "left"));
        assertEquals(-1, b.go(prompt, "down"));
        assertEquals(-1, b.go(close, "up"));
    }

    @Test
    public void keypadGridAndSideButtonsNavigatePredictably() {
        Builder b = new Builder();
        // 3×4 键盘（行中心 y=283/361/439/517）+ 右侧 4 个动作按钮
        String[] keys = {"1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "back"};
        for (int i = 0; i < 12; i++) {
            int col = i % 3, row = i / 3;
            b.add(100 + col * 150, 250 + row * 78, 136, 66, "srvKey:" + keys[i], "");
        }
        for (int i = 0; i < 4; i++) b.add(520, 250 + i * 74, 700, 60, "act" + i, "");
        assertEquals("1 down -> 4", 3, b.go(0, "down"));
        assertEquals("4 down -> 7", 6, b.go(3, "down"));
        assertEquals("7 down -> .", 9, b.go(6, "down"));
        assertEquals("2 right -> 3", 2, b.go(1, "right"));
        assertEquals("5 left -> 4", 3, b.go(4, "left"));
        // 从键盘右列向右能到右侧动作按钮区
        int rightFrom3 = b.go(2, "right");
        assertTrue("right from key 3 reaches side buttons, got " + rightFrom3, rightFrom3 >= 12);
    }

    @Test
    public void pillRowGroupNavigationAndFilterWrap() {
        Builder b = new Builder();
        for (int i = 0; i < 4; i++) b.add(500 + i * 190, 582, 176, 58, "pill" + i, "pill");
        assertEquals(1, SpatialFocus.findInGroup(b.n(), b.rects(), b.gs(), 0, "pill", "right"));
        assertEquals(-1, SpatialFocus.findInGroup(b.n(), b.rects(), b.gs(), 3, "pill", "right"));

        Builder f = new Builder();
        // 单行筛选胶囊：到头后横向循环，不跳到下面另一行筛选胶囊
        f.add(144, 240, 120, 40, "filterSrc", "");
        f.add(280, 240, 120, 40, "filterSrc", "");
        f.add(144, 296, 120, 40, "filterLevel", "");
        int last = 1, first = 0;
        assertEquals(first, f.go(last, "right")); // 环绕回第一个 filterSrc
        assertEquals(last, f.go(first, "left"));
    }

    @Test
    public void serverSetupRealKeypadExactCoordinatesMatchRemotePath() {
        Builder b = new Builder();
        // 与 ServerSetupModal.drawKeypad 完全一致的 1920×1080 坐标
        String[] keys = {"1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "back"};
        float lx = 344, ky = 96 + 296;
        for (int i = 0; i < 12; i++) {
            int col = i % 3, row = i / 3;
            b.add(lx + col * 150, ky + row * 76, 136, 64, "srvKey", "");
        }
        b.add(944, ky, 632, 60, "srvKeyExample", "");
        b.add(944, ky + 74, 632, 60, "baseCommit", "");
        b.add(944, ky + 148, 632, 60, "srvKeyClear", "");
        b.add(944, ky + 222, 632, 60, "baseCancelEdit", "");
        assertEquals("baseCommit(13) down -> clear(14)", 14, b.go(13, "down"));
        assertEquals("clear(14) left -> key 9(8)", 8, b.go(14, "left"));
        assertEquals("key 9(8) up -> key 6(5)", 5, b.go(8, "up"));
        assertEquals("key 6(5) left -> key 5(4)", 4, b.go(5, "left"));
        assertEquals("key 5(4) left -> key 4(3)", 3, b.go(4, "left"));
        assertEquals("key 4(3) down -> key 7(6)", 6, b.go(3, "down"));
        assertEquals("key 7(6) down -> dot(9)", 9, b.go(6, "down"));
        assertEquals("baseCommit(13) up -> example(12)", 12, b.go(13, "up"));
        // 网格内任意键方向键均不丢失焦点
        for (int i = 0; i < 16; i++) {
            for (String d : new String[]{"left", "right", "up", "down"}) {
                int t = b.go(i, d);
                assertTrue("from " + i + " " + d + " stays within modal nodes, got " + t, t == -1 || (t >= 0 && t < 16));
            }
        }
    }

    @Test
    public void practiceRealPillsAndQueueButtonsDoNotImplicitlyEnterWordMode() {
        Builder b = new Builder();
        // 与 PracticePage 一致：4 个 pill（y=582, h=58），prev/next/enterWord（y=674, h=34）
        b.add(519, 582, 176, 58, "replay", "pill");
        b.add(709, 582, 228, 58, "primary", "pill");
        b.add(951, 582, 216, 58, "shadow", "pill");
        b.add(1181, 582, 176, 58, "menuOpen", "pill");
        b.add(994, 674, 112, 34, "prev", "");
        b.add(1116, 674, 112, 34, "next", "");
        b.add(304, 674, 168, 34, "enterWord", "");
        // primary 上下键为纯空间寻焦（落 prev），调用方据此不会进入 wordMode
        int downFromPrimary = b.go(1, "down");
        assertEquals(4, downFromPrimary);
        assertEquals("prev(4) left -> enterWord(6)", 6, b.go(4, "left"));
        // 胶囊组内左右移动不切句、不串行
        assertEquals(2, SpatialFocus.findInGroup(b.n(), b.rects(), b.gs(), 1, "pill", "right"));
        assertEquals(-1, SpatialFocus.findInGroup(b.n(), b.rects(), b.gs(), 3, "pill", "right"));
    }

    @Test
    public void voiceModalExamplesReachableAndBottomThreeAligned() {
        Builder b = new Builder();
        // 底部 3 按钮（y=880, h=52）先注册为 0/1/2，示例指令按钮在其上方
        b.add(384, 880, 340, 52, "voiceRetry", "");
        b.add(740, 880, 360, 52, "voiceSystem", "");
        b.add(1366, 880, 170, 52, "voiceClose", "");
        // 与 VoiceModal 流式排布一致：第 2 行 3 个 chip 在 y=556，第 1 行在 y=506
        float[] xs2 = {384, 464, 578};
        for (int i = 0; i < 3; i++) b.add(xs2[i], 556, 100, 40, "voiceExample", "");
        for (int i = 0; i < 8; i++) b.add(384 + i * 130, 506, 120, 40, "voiceExample", "");
        assertEquals(1, b.go(0, "right"));
        assertEquals(2, b.go(1, "right"));
        int upFromRetry = b.go(0, "up");
        assertTrue("up from voiceRetry reaches a voiceExample chip, got " + upFromRetry, upFromRetry >= 3);
        assertEquals("from example chip back to bottom row", 0, b.go(upFromRetry, "down"));
    }
}
