package com.fubao.shadow.core;

/**
 * 电视遥控器导航辅助（纯 Java，便于 JVM 单测）：
 * 1) 跟读主屏「1 次返回回到真实来源页」与来源判定；
 * 2) 语料册离开前的滚动位置与焦点卡片记忆（返回时原位恢复，不弹回顶部）；
 * 3) 首页「再按一次返回退出」防误触判定。
 */
public final class TvNav {
    /** 两次返回间隔上限（ms），超过视为新一轮返回。 */
    public static final long EXIT_CONFIRM_MS = 2500L;

    private String practiceOrigin = "section";
    private int shelfScroll = 0;
    private String shelfAction = "";
    private String shelfData = "";
    private boolean hasShelfPos = false;
    private long lastHomeBackAt = Long.MIN_VALUE / 2;

    /**
     * 进入跟读主屏前记录来源页（在 show("practice") 内按切换前的页面调用）。
     * 只记录课程浏览页（语料册、句子清单、视频地图）；难点屏 / 评分对比 / 跟读内返回不覆盖原来源；
     * 首页快捷入口、语音、小结「下一节」等其它路径进入时重置为句子清单，避免残留旧来源。
     */
    public void noteEnterPractice(String fromPage) {
        if ("shelf".equals(fromPage) || "section".equals(fromPage) || "video".equals(fromPage)) {
            practiceOrigin = fromPage;
        } else if (!"hard".equals(fromPage) && !"compare".equals(fromPage) && !"practice".equals(fromPage)) {
            practiceOrigin = "section";
        }
    }

    /** 跟读页未在录音、无浮层时按返回应去的页面。 */
    public String backFromPractice() {
        return practiceOrigin == null ? "section" : practiceOrigin;
    }

    /** 离开语料册前往子页前保存当前滚动与焦点节点标识。 */
    public void saveShelfPos(int scroll, String action, String data) {
        this.shelfScroll = Math.max(0, scroll);
        this.shelfAction = action == null ? "" : action;
        this.shelfData = data == null ? "" : data;
        this.hasShelfPos = true;
    }

    public boolean hasShelfPos() { return hasShelfPos; }
    public int shelfScroll() { return shelfScroll; }
    public String shelfAction() { return shelfAction; }
    public String shelfData() { return shelfData; }

    /** 从子页返回语料册时是否应恢复原位置（只有从课程相关子页回来才恢复）。 */
    public boolean shouldRestoreShelfFrom(String fromPage) {
        return hasShelfPos && ("practice".equals(fromPage) || "video".equals(fromPage)
                || "section".equals(fromPage) || "level".equals(fromPage));
    }

    /** 主动重置语料册位置记忆（如手动重新加载目录后结构变化）。 */
    public void clearShelfPos() {
        hasShelfPos = false; shelfScroll = 0; shelfAction = ""; shelfData = "";
    }

    /**
     * 首页返回键防误触：第一次按返回 false（调用方弹 toast），间隔内第二次返回 true 并复位计时。
     */
    public boolean shouldExitHome(long nowMs) {
        if (nowMs - lastHomeBackAt <= EXIT_CONFIRM_MS && nowMs >= lastHomeBackAt) {
            lastHomeBackAt = Long.MIN_VALUE / 2;
            return true;
        }
        lastHomeBackAt = nowMs;
        return false;
    }

    /** 离开首页后清除待确认的退出状态。 */
    public void resetExitConfirm() { lastHomeBackAt = Long.MIN_VALUE / 2; }
}
