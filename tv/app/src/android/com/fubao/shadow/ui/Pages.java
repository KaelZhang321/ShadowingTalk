package com.fubao.shadow.ui;

import android.graphics.Canvas;

import java.util.HashMap;
import java.util.Map;

/**
 * 绘制层协调器（原 2500 行 Pages 按屏拆分后的入口）：
 * 持有各独立页面与浮层实例，每帧只驱动当前页绘制，统一维护背景、遮罩、toast 与焦点钳制。
 */
public final class Pages {
    private final Ui ui;
    private final Kit k;
    private final PageBase common;

    private final HomePage home;
    private final ShelfPage shelf;
    private final VideoPage video;
    private final SectionPage section;
    private final PracticePage practice;
    private final HardPage hard;
    private final ComparePage compare;
    private final SummaryPage summary;
    private final StatsPage stats;
    private final SettingsPage settings;
    private final WordsPage words;
    private final ReviewPage review;
    private final ListenPage listen;
    private final LevelPage level;

    private final WordModal wordModal;
    private final AiModal aiModal;
    private final ServerSetupModal serverSetupModal;
    private final LoopModal loopModal;
    private final MenuModal menuModal;
    private final VoiceModal voiceModal;

    private final Map<String, PageBase> screens = new HashMap<String, PageBase>();

    public Pages(Ui ui) {
        this.ui = ui;
        this.k = ui.kit;
        this.common = new PageBase(ui);
        this.home = new HomePage(ui);
        this.shelf = new ShelfPage(ui);
        this.video = new VideoPage(ui);
        this.section = new SectionPage(ui);
        this.practice = new PracticePage(ui);
        this.hard = new HardPage(ui);
        this.compare = new ComparePage(ui);
        this.summary = new SummaryPage(ui);
        this.stats = new StatsPage(ui);
        this.settings = new SettingsPage(ui);
        this.words = new WordsPage(ui);
        this.review = new ReviewPage(ui);
        this.listen = new ListenPage(ui);
        this.level = new LevelPage(ui);
        screens.put("home", this.home);
        screens.put("shelf", this.shelf);
        screens.put("video", this.video);
        screens.put("section", this.section);
        screens.put("practice", this.practice);
        screens.put("hard", this.hard);
        screens.put("compare", this.compare);
        screens.put("summary", this.summary);
        screens.put("stats", this.stats);
        screens.put("settings", this.settings);
        screens.put("words", this.words);
        screens.put("review", this.review);
        screens.put("listen", this.listen);
        screens.put("level", this.level);

        this.wordModal = new WordModal(ui);
        this.aiModal = new AiModal(ui);
        this.serverSetupModal = new ServerSetupModal(ui);
        this.loopModal = new LoopModal(ui);
        this.menuModal = new MenuModal(ui);
        this.voiceModal = new VoiceModal(ui);
    }

    private String lastTracePage = "";
    private String lastTraceModalName = "";
    private int lastTraceFoc = -2, lastTraceN = -1;
    private boolean lastTraceWordMode = false;
    private String lastTraceLabel = "\u0000";
    private boolean lastTraceAiRevealed = false;

    public void draw(Canvas c) {
        k.use(c);
        String modal = ui.modalName();
        PageBase screen = ui.isLoading() || ui.corpus == null ? null : screens.get(ui.cur);
        // 先捕获上一帧焦点标识（供筛选条把焦点胶囊滑入可视区），再清空节点列表
        String prevA = "", prevD = "";
        if (ui.foc >= 0 && ui.foc < ui.nodes.size()) {
            Node pf = ui.nodes.get(ui.foc);
            prevA = pf.action == null ? "" : pf.action;
            prevD = pf.data == null ? "" : pf.data;
        }
        ui.nodes.clear();
        ui.nodesEpoch++;
        common.sampleRec();
        common.bg();

        if (screen == null) {
            screen = common;
            common.prepare(true);
            common.pageLoading();
        } else {
            setPrevFocus(screen, prevA, prevD);
            screen.prepare(modal.length() == 0 && ui.busyMsg == null && !ui.isLoading());
            drawScreen(screen);
        }
        if (ui.busyMsg != null) common.drawBusy();
        if (modal.length() > 0) {
            PageBase m = null;
            if (ui.voiceOpen) m = voiceModal;
            else if (ui.serverSetupOpen) m = serverSetupModal;
            else if (ui.menuOpen) m = menuModal;
            else if (ui.aiOpen) m = aiModal;
            else if (ui.wordOpen) m = wordModal;
            else m = loopModal;
            if (m != null) {
                m.prepare(ui.busyMsg == null && !ui.isLoading());
                drawModal(m, modal);
            }
        }
        common.drawToast();
        ui.applyPendingFocus(ui.nodes);
        if (ui.foc >= ui.nodes.size()) ui.foc = Math.max(0, ui.nodes.size() - 1);
        // 节点在本帧重建后再输出一次 STATE，保证日志里的 fl / fa / na 与屏幕一致（实机自动化断言用）
        String modalName = ui.modalName();
        Node fn = ui.foc >= 0 && ui.foc < ui.nodes.size() ? ui.nodes.get(ui.foc) : null;
        String flab = fn == null ? "" : fn.label;
        if (ui.cur != lastTracePage || ui.foc != lastTraceFoc || !modalName.equals(lastTraceModalName)
                || ui.nodes.size() != lastTraceN || ui.wordMode != lastTraceWordMode || !flab.equals(lastTraceLabel)
                || ui.aiRevealed != lastTraceAiRevealed) {
            lastTracePage = ui.cur; lastTraceFoc = ui.foc; lastTraceModalName = modalName;
            lastTraceN = ui.nodes.size(); lastTraceWordMode = ui.wordMode; lastTraceLabel = flab;
            lastTraceAiRevealed = ui.aiRevealed;
            if (!ui.isLoading() && ui.corpus != null) ui.traceState();
        }
    }

    private static void setPrevFocus(PageBase s, String a, String d) {
        s.prevFocAction = a;
        s.prevFocData = d;
    }

    private void drawScreen(PageBase s) {
        if (s == home) home.draw();
        else if (s == shelf) shelf.draw();
        else if (s == video) video.draw();
        else if (s == section) section.draw();
        else if (s == practice) practice.draw();
        else if (s == hard) hard.draw();
        else if (s == compare) compare.draw();
        else if (s == summary) summary.draw();
        else if (s == stats) stats.draw();
        else if (s == settings) settings.draw();
        else if (s == words) words.draw();
        else if (s == review) review.draw();
        else if (s == listen) listen.draw();
        else level.draw();
    }

    private void drawModal(PageBase m, String modalName) {
        if (m == voiceModal) voiceModal.draw();
        else if (m == serverSetupModal) serverSetupModal.draw();
        else if (m == menuModal) menuModal.draw();
        else if (m == aiModal) aiModal.draw();
        else if (m == wordModal) wordModal.draw();
        else loopModal.draw();
    }
}
