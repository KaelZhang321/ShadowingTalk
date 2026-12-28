package com.fubao.shadow.core;

/**
 * 电视遥控器方向键空间寻焦算法（纯 Java，无 Android 依赖）。
 * 输入为各可聚焦节点的矩形坐标（1920×1080 设计坐标系），输出目标节点下标；找不到返回 -1。
 * 设计原则（对齐 Android TV D-pad 习惯）：
 * 1. 左右移动优先锁定「同一行」内的最近邻居，避免从横向按钮/胶囊跳到下一行。
 * 2. 筛选胶囊与课程卡片行内到头时，横向环绕本组（不跳到相邻筛选行）。
 * 3. 上下移动（以及左右没有同行邻居时）在对应半平面内按主轴距离 + 1.6 倍副轴距离加权找最近节点。
 */
public final class SpatialFocus {
    private SpatialFocus() { }

    /**
     * @param rects 每个节点 4 个浮点 [x, y, w, h]，长度 = n*4
     * @param groups 分组标签（如 "pill"），可为 null
     * @param actions 节点 action（用于判断筛选行/课程卡横向环绕），可为 null
     */
    public static int findNearest(int n, float[] rects, String[] groups, String[] actions, int from, String dir) {
        if (n <= 0 || rects == null || rects.length < n * 4 || from < 0 || from >= n || dir == null) return -1;
        boolean left = "left".equals(dir), right = "right".equals(dir);
        boolean up = "up".equals(dir), down = "down".equals(dir);
        if (!(left || right || up || down)) return -1;
        float cx = centerX(rects, from), cy = centerY(rects, from);
        float ch = rects[from * 4 + 3];

        if (left || right) {
            int sameRow = scanRow(n, rects, from, cx, cy, ch, left);
            if (sameRow >= 0) return sameRow;
            // 同一组横向环绕（筛选胶囊、课程卡片）
            if (actions != null) {
                String a = actions[from];
                if (a != null && (a.startsWith("filter") || "openReal".equals(a))) {
                    int first = -1, last = -1, count = 0;
                    for (int i = 0; i < n; i++) {
                        if (a.equals(actions[i])) { if (first < 0) first = i; last = i; count++; }
                    }
                    if (count > 1) {
                        // 按坐标顺序找相邻同组项（比下标 ±1 更稳，因为卡片可能分批注册）
                        int t = nextInGroupSpatial(rects, n, from, cx, cy, a, actions, right);
                        if (t >= 0) return t;
                        return right ? first : last;
                    }
                }
            }
        }
        int best = -1;
        float bd = Float.MAX_VALUE;
        for (int i = 0; i < n; i++) {
            if (i == from) continue;
            float ex = centerX(rects, i), ey = centerY(rects, i);
            float dx = ex - cx, dy = ey - cy;
            boolean ok = (left && dx < -8) || (right && dx > 8) || (up && dy < -8) || (down && dy > 8);
            if (!ok) continue;
            float d = (left || right) ? (Math.abs(dx) + Math.abs(dy) * 1.8f) : (Math.abs(dy) + Math.abs(dx) * 1.6f);
            if (d < bd) { bd = d; best = i; }
        }
        return best;
    }

    /** 只在指定分组内沿方向找最近节点（跟读胶囊行内左右移动不串到别的行）。 */
    public static int findInGroup(int n, float[] rects, String[] groups, int from, String group, String dir) {
        if (n <= 0 || rects == null || groups == null || group == null || from < 0 || from >= n) return -1;
        boolean left = "left".equals(dir);
        if (!left && !"right".equals(dir)) return -1;
        float cx = centerX(rects, from), cy = centerY(rects, from);
        int best = -1;
        float bd = Float.MAX_VALUE;
        for (int i = 0; i < n; i++) {
            if (i == from || !group.equals(groups[i])) continue;
            float dx = centerX(rects, i) - cx, dy = centerY(rects, i) - cy;
            if ((left && dx < -8) || (!left && dx > 8)) {
                float d = Math.abs(dx) + Math.abs(dy) * 1.6f;
                if (d < bd) { bd = d; best = i; }
            }
        }
        return best;
    }

    private static int scanRow(int n, float[] rects, int from, float cx, float cy, float ch, boolean left) {
        int best = -1;
        float bd = Float.MAX_VALUE;
        for (int i = 0; i < n; i++) {
            if (i == from) continue;
            float eh = rects[i * 4 + 3];
            float tol = Math.max(24f, Math.min(ch, eh) * 0.5f);
            if (Math.abs(centerY(rects, i) - cy) > tol) continue;
            float dx = centerX(rects, i) - cx;
            if (left ? dx >= -8 : dx <= 8) continue;
            float d = Math.abs(dx);
            if (d < bd) { bd = d; best = i; }
        }
        return best;
    }

    /** 在同组内找视觉上正右方/正左方最近的卡片（同行优先，否则就近行内顺延）。 */
    private static int nextInGroupSpatial(float[] rects, int n, int from, float cx, float cy,
                                          String action, String[] actions, boolean right) {
        int best = -1;
        float bd = Float.MAX_VALUE;
        for (int i = 0; i < n; i++) {
            if (i == from || !action.equals(actions[i])) continue;
            float dx = centerX(rects, i) - cx;
            if (right ? dx <= 8 : dx >= -8) continue;
            float d = Math.abs(dx) + Math.abs(centerY(rects, i) - cy) * 2f;
            if (d < bd) { bd = d; best = i; }
        }
        return best;
    }

    private static float centerX(float[] r, int i) { return r[i * 4] + r[i * 4 + 2] / 2f; }
    private static float centerY(float[] r, int i) { return r[i * 4 + 1] + r[i * 4 + 3] / 2f; }
}
