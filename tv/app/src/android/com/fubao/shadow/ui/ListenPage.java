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

/** ListenPage —— 由 Pages 按屏拆分出的独立绘制类。 */
final class ListenPage extends PageBase {
    ListenPage(Ui ui) { super(ui); }

    void draw() {
        Model.Video v = ui.curVideo;
        if (v == null || ui.curSec == null || ui.curSents.length == 0) {
            header("泛听模式", "泛听模式", "连续播放整节 / 整个视频 · 只听不跟 · 只累计专注时间", null);
            hint("当前没有可播放的语料 · ‹返回› 首页");
            return;
        }
        int n = ui.curSents.length;
        int ls = Ui.clamp(ui.listenS, 0, n - 1);
        Model.Sentence s = ui.curSents[ls];
        boolean playing = ui.listenOn && !ui.listenPaused;
        header("泛听模式 · 被动输入", "泛听模式",
                "连续播放 · 只听不跟 · 只累计专注时间（每日目标 " + Progress.DAY_TARGET_MIN + " 分钟），不计跟读遍数、不评分",
                "小节 " + (ui.secIdx + 1) + " / " + v.sections.length + " · 第 " + (ls + 1) + " / " + n + " 句");

        // 舞台卡
        float cx0 = 144, cy0 = 190, cw0 = 1632, ch0 = 318;
        k.shadowDown(cx0, cy0, cw0, ch0, 24);
        k.gradRound(cx0, cy0, cw0, ch0, 24, 0xFF1A2B3B, 0xFF121D28, true);
        k.strokeRound(cx0, cy0, cw0, ch0, 24, Theme.LINE, 1.2f);
        k.strokeRound(cx0 + 1.5f, cy0 + 1.5f, cw0 - 3, ch0 - 3, 22.5f, 0x12FFFFFF, 1f);
        float ix = cx0 + 34, iw = cw0 - 68;
        String stateTxt = playing ? "● 连续播放中" : ui.listenPaused ? "❚❚ 已暂停"
                : ui.streamPreparing ? "… 正在准备在线流" : "■ 未播放 / 已播完";
        int stateCol = playing ? Theme.TEAL : ui.listenPaused ? Theme.AMBER : Theme.MUTED;
        int stateBg = playing ? T_BG : ui.listenPaused ? T_AMB : T_MUT;
        float chx = ix;
        chx += chip(stateTxt, chx, cy0 + 24, 30, stateBg, stateCol, 15) + 10;
        chx += chip(Fmt.capFirst(v.title), chx, cy0 + 24, 30, T_MUT, Theme.INK2, 15) + 10;
        chip("泛听 · 不评分", chx, cy0 + 24, 30, T_VIO, Theme.VIOLET, 15);
        k.wrap(s.text, ix, cy0 + 78, iw, 34, Theme.INK, true, 1.34f, 3);
        double durMs = Math.max(1, s.durMs);
        double el = 0;
        if (ui.listenOn) el = ui.listenPaused ? ui.listenElapsedMs : (double) (Ui.now() - ui.anchorUptime);
        el = Math.max(0, Math.min(durMs, el));
        k.bar(ix, cy0 + ch0 - 68, iw, 9, (float) (el / durMs), ui.listenPaused ? Theme.AMBER : Theme.TEAL, Theme.CARD2);
        k.textL(Fmt.fmtSec((int) (el / 1000)) + " / " + Fmt.fmtSec((int) (durMs / 1000)) + " 秒 · " + Math.max(1, Math.round(ui.curSec.wpm))
                        + " wpm · 第 " + (ls + 1) + " 句", ix, cy0 + ch0 - 38, 16, Theme.MUTED, false);
        k.textR("本节 " + n + " 句 · 还剩 " + (n - ls - 1) + " 句 · 今日专注 " + Math.max(0, ui.progress.focusOn(ui.today()) / 60) + " 分钟",
                cx0 + cw0 - 34, cy0 + ch0 - 38, 16, Theme.MUTED, false);

        // 控制按钮（foc=0 = 开始 / 暂停泛听）
        float by = 534, bh = 58, bx = 144;
        btnI(playing ? "pause" : "play", "listenToggle", "", playing ? "暂停泛听" : (ui.listenPaused ? "继续泛听" : "开始泛听"),
                playing ? "暂停泛听" : (ui.listenPaused ? "继续泛听" : "开始泛听"), bx, by, 280, bh, true, false, "", Node.SCROLL_NONE, 29, 21);
        bx += 294;
        btnI("next", "listenNextSec", "", "下一节", "下一节", bx, by, 200, bh, false, false, "", Node.SCROLL_NONE, 29, 20);
        bx += 214;
        btnI("mic", "listenPractice", "", "切到跟读练这句", "切到跟读练这句", bx, by, 260, bh, false, false, "", Node.SCROLL_NONE, 29, 20);
        bx += 274;
        btnI("home", "listenHome", "", "回首页", "回首页", bx, by, 180, bh, false, false, "", Node.SCROLL_NONE, 29, 20);
        k.textR("返回键 离开并停止播放", R, by + 82, 15.5f, Theme.MUTED, false);

        // 三张说明卡
        float iy = 624, ih = 232, iw3 = 528;
        card(144, iy, iw3, ih, 22);
        k.textL("泛听规则", 174, iy + 32, 16, Theme.TEAL, true);
        String[] rules = {
                "只计专注时间：在本页停留多久就累计多少；暂停、离开、息屏即停止计时",
                "不计遍数 / 不评分：不进入七步法步骤，不影响跟读进度与小结",
                "自动推进：一句播完自动下一句，小节播完自动下一节，全部播完自动停"
        };
        float ry = iy + 62;
        for (int i = 0; i < rules.length; i++) {
            k.fillCircle(180, ry + 10, 3.5f, Theme.ORANGE);
            ry += k.wrap(rules[i], 196, ry, iw3 - 78, 15.5f, Theme.INK2, false, 1.42f, 2) + 12;
        }

        card(688, iy, iw3, ih, 22);
        k.textL("今日专注目标", 718, iy + 32, 16, Theme.TEAL, true);
        int todayM = ui.progress.todayMinutes(ui.todayDays());
        boolean ok = todayM >= Progress.DAY_TARGET_MIN;
        k.textL(todayM + " / " + Progress.DAY_TARGET_MIN + " 分钟", 718, iy + 82, 34, ok ? Theme.TEAL : Theme.ORANGE, true);
        k.bar(718, iy + 108, iw3 - 60, 10, Math.min(1f, todayM / (float) Progress.DAY_TARGET_MIN), ok ? Theme.TEAL : Theme.ORANGE, Theme.CARD2);
        k.textL((ok ? "已达标" : "还差 " + Math.max(0, Progress.DAY_TARGET_MIN - todayM) + " 分钟") + " · 本周打卡 "
                + ui.progress.thisWeekDays(ui.todayDays()) + " / " + Progress.WEEK_TARGET + " 次 · 第 "
                + ui.progress.planWeek(ui.todayDays()) + " / " + Progress.PLAN_WEEKS + " 周", 718, iy + 142, 15, Theme.INK2, false);
        k.textL("泛听专注与跟读专注合并计入每日 / 每周目标", 718, iy + 172, 14, Theme.MUTED, false);
        k.textL("8 周计划：每周 ≥" + Progress.WEEK_TARGET + " 次 · 每次 ≥" + Progress.DAY_TARGET_MIN + " 分钟", 718, iy + 196, 14, Theme.MUTED, false);

        card(1220, iy, 556, ih, 22);
        k.textL("当前视频与小节", 1250, iy + 32, 16, Theme.TEAL, true);
        k.wrap(Fmt.capFirst(v.title), 1250, iy + 58, 500, 18, Theme.INK, true, 1.35f, 2);
        k.textL(spk(v) + " · " + v.channel, 1250, iy + 128, 15, Theme.INK2, false);
        k.textL("小节 " + (ui.secIdx + 1) + " / " + v.sections.length + " · " + ui.curSec.startLabel + "–" + ui.curSec.endLabel
                + " · " + n + " 句 · " + Math.max(1, Math.round(ui.curSec.wpm)) + " wpm · " + ui.curSec.difficulty, 1250, iy + 156, 15, Theme.MUTED, false);
        k.textL("想换视频 / 小节：回语料册或跟读主屏切小节后再进泛听", 1250, iy + 184, 14, Theme.MUTED, false);
        hint("‹←→› 选按钮 · ‹OK› 执行 · 进入本页即自动连续播放 · ‹返回› 首页并停止播放 · 泛听只累计专注时间，不计遍数不评分");
    }
}
