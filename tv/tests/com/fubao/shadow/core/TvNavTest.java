package com.fubao.shadow.core;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

/** 电视导航与位置恢复辅助（TvNav）单元测试。 */
public class TvNavTest {
    @Test public void practiceReturnsToRealOrigin() {
        TvNav n = new TvNav();
        // 默认（未记录或数字键 / 小结下一节进入）回句子清单，保持原有习惯
        assertEquals("section", n.backFromPractice());
        n.noteEnterPractice("summary");
        assertEquals("section", n.backFromPractice());
        n.noteEnterPractice("shelf");
        assertEquals("shelf", n.backFromPractice());
        // 从 shelf 开练后进入小结 / 难点再回来，origin 不被污染
        n.noteEnterPractice("practice");
        n.noteEnterPractice("hard");
        assertEquals("shelf", n.backFromPractice());
        n.noteEnterPractice("home");
        assertEquals("section", n.backFromPractice());
        n.noteEnterPractice("section");
        assertEquals("section", n.backFromPractice());
        n.noteEnterPractice("video");
        assertEquals("video", n.backFromPractice());
    }

    @Test public void shelfPositionRestoredOnlyFromChildPages() {
        TvNav n = new TvNav();
        assertFalse(n.hasShelfPos());
        n.saveShelfPos(420, "openReal", "vid123");
        assertTrue(n.hasShelfPos());
        assertEquals(420, n.shelfScroll());
        assertEquals("openReal", n.shelfAction());
        assertEquals("vid123", n.shelfData());
        assertTrue(n.shouldRestoreShelfFrom("practice"));
        assertTrue(n.shouldRestoreShelfFrom("level"));
        assertFalse(n.shouldRestoreShelfFrom("home"));
        assertFalse(n.shouldRestoreShelfFrom("settings"));
        n.clearShelfPos();
        assertFalse(n.shouldRestoreShelfFrom("practice"));
    }

    @Test public void doubleBackToExitPreventsAccidentalQuit() {
        TvNav n = new TvNav();
        assertFalse(n.shouldExitHome(10000L));           // 第一次：提示
        assertFalse(n.shouldExitHome(10000L + 3000L));   // 超时：重新计时，仍不退出
        assertTrue(n.shouldExitHome(10000L + 3000L + 800L)); // 间隔内第二次：退出
        assertFalse(n.shouldExitHome(10000L + 4000L));   // 退出后状态已复位，不会连续误退
        n.resetExitConfirm();
        assertFalse(n.shouldExitHome(10000L + 4500L));
    }
}
