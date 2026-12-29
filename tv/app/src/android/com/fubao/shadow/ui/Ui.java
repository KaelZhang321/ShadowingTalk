package com.fubao.shadow.ui;

import android.content.Context;
import android.content.SharedPreferences;
import android.media.MediaPlayer;
import android.os.SystemClock;
import android.util.Log;
import com.fubao.shadow.audio.Recorder;
import com.fubao.shadow.audio.StreamPlayer;
import com.fubao.shadow.core.AiTemplates;
import com.fubao.shadow.core.Dates;
import com.fubao.shadow.core.Deck;
import com.fubao.shadow.core.Fmt;
import com.fubao.shadow.core.LoopConfig;
import com.fubao.shadow.core.Model;
import com.fubao.shadow.core.Plan;
import com.fubao.shadow.core.PracticeState;
import com.fubao.shadow.core.Progress;
import com.fubao.shadow.core.QuoteFinder;
import com.fubao.shadow.core.ReviewQueue;
import com.fubao.shadow.core.ShadowScore;
import com.fubao.shadow.core.Shelf;
import com.fubao.shadow.core.Steps;
import com.fubao.shadow.core.TvNav;
import com.fubao.shadow.core.VocabBook;
import com.fubao.shadow.core.VoiceCommands;
import com.fubao.shadow.core.WordResolver;
import com.fubao.shadow.data.OnlineApi;
import com.fubao.shadow.data.ThumbLoader;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;
import com.fubao.shadow.ui.Ui.HardItem;
import com.fubao.shadow.ui.Ui.Host;

/**
 * 状态与门面前端（Facade）：只持有全部 UI 状态字段、SharedPreferences 持久化基础方法、
 * 服务配置/浮层互斥状态方法与对 8 个独立职责控制器的委托。
 * 业务实现已拆分到同包下的 Catalog / Study / Playback / Session / WordAi / Voice / ServerSetup / UiInput 控制器类。
 */
public final class Ui {
    public static final String TAG = "ShadowTV";

    public static final String VERSION = "1.4.0";

    public static final String PREF = "shadow_prefs";

    public static final String[] PAGES = {"home", "shelf", "video", "section", "practice", "hard", "compare", "summary", "stats", "settings", "words", "review", "listen", "level"};

    public static final String[] PNAMES = {"首页", "在线语料册", "视频分段 / 小节地图", "小节句子清单", "跟读主屏", "难点屏", "跟读评分 · 录音对比", "小节小结", "学习记录", "设置与诊断", "生词本 · 词库", "今日复习", "泛听模式", "听力自测定级"};

    public static final int W = 1920, H = 1080;

    public static final int LEAD_MS = 220, TAIL_MS = 380;

    public interface Host {
        Context ctx();
        void invalidate();
        void postDelayed(Runnable r, long ms);
        void removeCallbacks(Runnable r);
        boolean hasRecordPermission();
        void requestRecordPermission();
        void exitApp();
        /** 通过 Android SpeechRecognizer 调用电视系统语音识别服务（听写）。 */
        void startVoiceRecognition();
        /** 取消正在进行的系统语音识别。 */
        void stopVoiceRecognition();
        /** 调起电视自带智能助手（android.intent.action.ASSIST）；无入口返回 false。 */
        boolean openSystemAssistant();
    }

    public static final class HardItem {
        public final int si; public final String type, from, to, hint;
        HardItem(int si, String type, String from, String to, String hint) { this.si = si; this.type = type; this.from = from; this.to = to; this.hint = hint; }
    }

    public final Host host;

    public final OnlineApi api;

    public final ThumbLoader thumbs;

    public final SharedPreferences sp;

    public final Kit kit = new Kit();

    public int viewW = 1920, viewH = 1080;

    public float scaleX = 1f, scaleY = 1f;

    public final List<Node> nodes = new ArrayList<Node>();

    public int nodesEpoch = 0;                       // 每次 Pages.draw 重建节点后自增，驱动 traceState 汇总缓存

    long cachedNodesEpoch = -1;

    String cachedNaJson = "[]", cachedNacJson = "{}";

    public final TvNav tvNav = new TvNav();

    String pendingFocusAction = null, pendingFocusData = null;

    int pendingFocusScroll = 0;

    public int foc = 0;

    public final int[] vpPage = new int[2], vpWord = new int[2], vpAi = new int[2];

    public int pageScroll = 0, pageMaxScroll = 0, wordScroll = 0, wordMaxScroll = 0, aiScroll = 0, aiMaxScroll = 0;

    public long lastDrawMs = 0, maxDrawMs = 0;

    public int drawFrames = 0;

    public Model.Corpus corpus;

    public Deck deck;

    public boolean loading = true, loadFailed = false;

    public String loadErr = "", lastNetErr = "";

    public long deckMs = -1, corpusMs = -1, videoFetchMs = -1;

    public long onlineCatalogAt = 0;

    public String cur = "home";

    public Model.Video curVideo;

    public int secIdx = 0;

    public Model.Section curSec;

    public Model.Sentence[] curSents = new Model.Sentence[0];

    public final PracticeState P = new PracticeState();

    public LoopConfig loopCfg = new LoopConfig();

    public Progress progress = new Progress();

    public VocabBook vocab = new VocabBook();

    public boolean wordMode = false, wordOpen = false, aiOpen = false, aiShowPrompt = false, loopOpen = false;

    public boolean menuOpen = false;                 // 跟读主屏「更多」二级菜单

    public boolean voiceOpen = false;                // 语音指令浮层（对接电视系统语音识别）

    public boolean serverSetupOpen = false;          // 服务地址配置浮层（设置页「服务地址与连接」按钮）

    public boolean serverSetupEditing = false;       // 自定义 IPv4 输入中

    public String serverSetupInput = "";             // 自定义地址输入缓冲

    public String serverSetupMsg = "";               // 校验结果 / 提示

    public boolean voiceListening = false;

    public String voiceText = "", voicePartial = "", voiceErr = "", voiceSay = "";

    VoiceCommands.Cmd pendingVoice = null;   // 非跟读页收到的语音指令：进入跟读主屏后自动执行

    public int voiceTries = 0, voiceOks = 0;

    public int wIdx = 0;

    public String wordFrom = "practice";

    public WordResolver.WordInfo wordInfo;

    public QuoteFinder.Quote wordCtx;

    public String wordKey = "";

    public String aiKind = "word";

    public long aiRevealAt = 0;

    public boolean aiRevealed = false;

    public String shelfSrc = "全部", shelfLevel = "全部", shelfDur = "全部", shelfTopic = "全部";

    public boolean shelfOnlyPlayable = false;          // 仅看可播放（音频源可用）课程，默认关闭

    public int wordsTab = 0;

    public int wordsItemsShown = 0;

    public boolean[] hardChecked = new boolean[0];

    public int hardCount = 0;

    public final StreamPlayer player;

    public String streamVid = null;

    public boolean streamReady = false, streamPreparing = false, streamFailed = false;

    public String streamErr = "";

    public boolean streamAudioUnavailable = false;   // 本次失败属于课程无音频源（502 audio_unavailable / 目录 audioPlayable=false）

    public int audioResolveMs = -1, audioPrepareMs = -1, firstAudioMs = -1, streamErrorCount = 0;

    public int streamReopenCount = 0;

    public long streamOpenAt = 0;

    public long anchorUptime = 0;

    public long oneShotUntil = 0;

    int streamReq = 0, epoch = 0, gen = 0, playToken = 0;

    Runnable pendingReady;

    String pendingReadyVid;

    public final Recorder recorder;

    public Recorder.Result lastRec;

    public ShadowScore.Result lastScore;             // 最近一次录音的本地评分（跨页保留）

    public boolean shadowPending = false;            // 已按「跟读」：原声播完自动开始录音

    boolean replayOnce = false;              // 确认步里手动「重听」：只播一遍，不推进步骤

    public String recPurpose = "record";             // 本次录音来源：shadow（跟读）/ record（录音键/第 7 步）

    boolean shadowAfterPerm = false, recordAfterPerm = false;

    public int recCount = 0, audioRecMs = 0;

    public String micErr = "", micSource = "";

    public boolean recPermissionPending = false;

    MediaPlayer recPlayer;

    public long recPlayerUntil = 0;

    public String busyMsg = null;

    public String busySub = "";

    long practiceEnteredAt = 0;

    long lastAnimTick = 0;

    public String toastMsg = null;

    public long toastUntil = 0;

    public final List<String[]> wordsCache = new ArrayList<String[]>();

    public String infoExtra = "";

    public boolean listenOn = false, listenPaused = false;

    public int listenS = 0;

    public double listenElapsedMs = 0;

    long listenFocusAccumMs = 0;   // 泛听已累计的「真正在播放」时长（暂停/后台/离开不计）

    long listenFocusFrom = 0;      // 当前连续播放段的起点（0 表示未计时）

    public int userLevel = 0;                 // 0 未测 / 1 泛听档 / 2 精练档 / 3 暂缓档

    public boolean shelfShowAll = false;      // 语料册忽略档位隐藏，显示全部难度

    public String reviewFrom = "home";

    public boolean srsSyncMode = false;                  // 复习页切换到「Mac 同步」FSRS 牌组
    public final java.util.List<OnlineApi.SrsItem> srsSyncItems = new java.util.ArrayList<>();
    public String srsSyncStatus = "尚未拉取 Mac 复习牌组";
    public boolean srsSyncLoading = false;

    public boolean llmConfigured = false, llmChecked = false, llmBusy = false;

    public String llmModel = "", llmHost = "", llmNote = "", llmErr = "", llmVersion = "";

    public long llmCheckedAt = 0, llmTestMs = -1;

    public String aiSource = "local", aiModel = "", aiError = "";

    List<AiTemplates.Sec> aiLlmSecs = null;

    int aiReqSeq = 0;

    public static long now() { return SystemClock.uptimeMillis(); }

    public String today() { return Dates.ymd(Dates.today()); }

    public int todayDays() { return Dates.today(); }

    public void toast(String msg) {
        if (msg == null) { toastMsg = null; toastUntil = 0; return; }
        toastMsg = msg; toastUntil = now() + 1900;
        host.invalidate();
    }

    public void closeAllModals() {
        wordOpen = false; aiOpen = false; aiShowPrompt = false; loopOpen = false; menuOpen = false;
        serverSetupOpen = false; serverSetupEditing = false; serverSetupMsg = "";
        wordScroll = 0; aiScroll = 0; wordMaxScroll = 0; aiMaxScroll = 0;
        if (voiceOpen || voiceListening) {
            voiceOpen = false; voiceListening = false; voicePartial = ""; voiceErr = ""; voiceSay = "";
            host.stopVoiceRecognition();
        }
    }

    /** 当前顶层浮层名称（唯一事实源；word 之上再开 ai 时返回 ai）。 */
    public String modalName() {
        return serverSetupOpen ? "server" : voiceOpen ? "voice" : menuOpen ? "menu" : aiOpen ? "ai" : wordOpen ? "word" : loopOpen ? "loop" : "";
    }

    public boolean anyModal() {
        return modalName().length() > 0;
    }

    /**
     * 返回键统一先关最上层浮层：返回 true 表示本次返回已被浮层消费。
     * 收敛原先散落在 handleBack / onKey 中的两段重复 serverSetup 特判。
     */
    boolean closeTopModal() {
        if (serverSetupOpen) {
            if (serverSetupEditing) { serverSetupEditing = false; serverSetupMsg = ""; foc = 2; host.invalidate(); traceState(); }
            else { serverSetupOpen = false; host.invalidate(); traceState(); }
            return true;
        }
        if (voiceOpen) { closeVoice(); return true; }
        if (menuOpen) { closeMenu(); return true; }
        if (aiOpen) {
            if (aiShowPrompt) { aiShowPrompt = false; aiScroll = 0; toast("返回解析"); host.invalidate(); traceState(); return true; }
            closeAi(); return true;
        }
        if (wordOpen) { closeWord(); return true; }
        if (loopOpen) { closeLoop(); return true; }
        return false;
    }

    public int wordsTotal = 0;

    public Node nodeAt(int i) { return (i >= 0 && i < nodes.size()) ? nodes.get(i) : null; }

    public boolean isLoading() { return loading || loadFailed; }

    public static String esc(String s) {
        if (s == null) return "";
        StringBuilder b = new StringBuilder(s.length() + 8);
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '"': b.append("\\\""); break;
                case '\\': b.append("\\\\"); break;
                case '\n': b.append("\\n"); break;
                case '\r': b.append("\\r"); break;
                case '\t': b.append("\\t"); break;
                default: if (c < 0x20) b.append(' '); else b.append(c);
            }
        }
        return b.toString();
    }

    public static String shortTxt(String s, int n) {
        if (s == null) return "";
        String t = s.replace('\n', ' ').trim();
        return t.length() <= n ? t : t.substring(0, Math.max(0, n - 1)) + "…";
    }

    public static int clamp(int v, int lo, int hi) { return v < lo ? lo : (v > hi ? hi : v); }

    public static int parseInt(String s, int def) {
        try { return Integer.parseInt(s.trim()); } catch (Exception e) { return def; }
    }

    private final CatalogController catalog = new CatalogController(this);
    private final StudyController study = new StudyController(this);
    private final PlaybackController playback = new PlaybackController(this);
    private final SessionController session = new SessionController(this);
    private final WordAiController wordAi = new WordAiController(this);
    private final VoiceController voice = new VoiceController(this);
    private final ServerSetupController serverCfg = new ServerSetupController(this);
    private final UiInputController input = new UiInputController(this);

    public Ui(Host host, OnlineApi api, ThumbLoader thumbs) {
        this.host = host;
        this.api = api;
        this.thumbs = thumbs;
        this.sp = host.ctx().getSharedPreferences(PREF, Context.MODE_PRIVATE);
        this.player = new StreamPlayer();
        this.recorder = new Recorder();
        long t0 = now();
        deck = loadDeck();
        deckMs = now() - t0;
        loopCfg = LoopConfig.fromJson(sp.getString("loop", null));
        vocab = VocabBook.fromJson(sp.getString("vocab", null));
        progress = Progress.fromJson(sp.getString("progress", null));
        userLevel = sp.getInt("user_level", 0);
        shelfShowAll = sp.getBoolean("shelf_show_all", false);
        startCatalog();
    }

    Deck loadDeck() {
        return this.catalog.loadDeck();
    }

    public void saveLoopCfg() {
        this.wordAi.saveLoopCfg();
    }

    public void saveVocab() {
        this.wordAi.saveVocab();
    }

    public void saveProgress() {
        this.study.saveProgress();
    }

    public void saveLast() {
        this.session.saveLast();
    }

    public void openServerSetup() {
        this.serverCfg.openServerSetup();
    }

    void applyServerBase(final String cand, final boolean save) {
        this.serverCfg.applyServerBase(cand, save);
    }

    void scanLanBase() {
        this.serverCfg.scanLanBase();
    }

    String parseIpv4Digits(String digits) {
        return this.serverCfg.parseIpv4Digits(digits);
    }

    void commitServerInput() {
        this.serverCfg.commitServerInput();
    }

    public void startCatalog() {
        this.catalog.startCatalog();
    }

    void fetchCatalogNow(final long t0) {
        this.catalog.fetchCatalogNow(t0);
    }

    void initTargetFromPrefs() {
        this.catalog.initTargetFromPrefs();
    }

    public void ensureSec() {
        this.catalog.ensureSec();
    }

    public Model.Sentence curSentence() {
        return this.catalog.curSentence();
    }

    public boolean isVideoLoaded(Model.Video v) {
        return this.catalog.isVideoLoaded(v);
    }

    public void fetchVideoThen(final String vid, final Runnable then) {
        this.catalog.fetchVideoThen(vid, then);
    }

    public void show(String p) {
        this.session.show(p);
    }

    public void applyPendingFocus(List<Node> list) {
        this.session.applyPendingFocus(list);
    }

    void initHardChecked() {
        this.wordAi.initHardChecked();
    }

    public List<HardItem> hardItems() {
        return this.wordAi.hardItems();
    }

    void stopAudioInternal() {
        this.playback.stopAudioInternal();
    }

    public void ensureStreamForCurrent(Runnable onReady) {
        this.playback.ensureStreamForCurrent(onReady);
    }

    void startStreamOpen(final String vid, Runnable onReady) {
        this.playback.startStreamOpen(vid, onReady);
    }

    void handleStreamError(int myReq, String vid, String err, boolean fromFetch) {
        this.playback.handleStreamError(myReq, vid, err, fromFetch);
    }

    void onPlayerCompleted() {
        this.playback.onPlayerCompleted();
    }

    public void startStep() {
        this.playback.startStep();
    }

    void startSentenceAudio() {
        this.playback.startSentenceAudio();
    }

    public String stepLabel(int step) {
        return this.playback.stepLabel(step);
    }

    void onLapComplete() {
        this.playback.onLapComplete();
    }

    void schedule(final int myGen, final int myEpoch, long delayMs, final Runnable r) {
        this.playback.schedule(myGen, myEpoch, delayMs, r);
    }

    public boolean onFrame() {
        return this.playback.onFrame();
    }

    public void togglePlay() {
        this.playback.togglePlay();
    }

    public void handlePrimary() {
        this.playback.handlePrimary();
    }

    public void replay() {
        this.playback.replay();
    }

    public void nextSent() {
        this.playback.nextSent();
    }

    public void prevSent() {
        this.playback.prevSent();
    }

    public void setCC(boolean on) {
        this.playback.setCC(on);
    }

    public void toggleCC() {
        this.playback.toggleCC();
    }

    public void setSpeed(float ns) {
        this.playback.setSpeed(ns);
    }

    public void toggleSpeed() {
        this.playback.toggleSpeed();
    }

    void listenFocusResume() {
        this.playback.listenFocusResume();
    }

    void listenFocusPause() {
        this.playback.listenFocusPause();
    }

    void flushListenFocus() {
        this.playback.flushListenFocus();
    }

    public void openListen() {
        this.playback.openListen();
    }

    public void toggleListen() {
        this.playback.toggleListen();
    }

    void startListenSentence() {
        this.playback.startListenSentence();
    }

    void listenAdvance() {
        this.playback.listenAdvance();
    }

    public void listenNextSec() {
        this.playback.listenNextSec();
    }

    public void toggleQuickMode() {
        this.session.toggleQuickMode();
    }

    public List<ReviewQueue.Item> reviewItems() {
        return this.study.reviewItems();
    }

    public int reviewDueCount() {
        return this.study.reviewDueCount();
    }

    public String reviewLabel(ReviewQueue.Item it) {
        return this.study.reviewLabel(it);
    }

    public String reviewStageLabel(ReviewQueue.Item it) {
        return this.study.reviewStageLabel(it);
    }

    public void reviewKnow(int idx) {
        this.study.reviewKnow(idx);
    }

    public void reviewForgot(int idx) {
        this.study.reviewForgot(idx);
    }

    public void playReviewItem(int idx) {
        this.study.playReviewItem(idx);
    }

    public void toggleReviewSource() { this.study.toggleReviewSource(); }

    public void fetchSrsSync() { this.study.fetchSrsSync(); }

    public void srsSyncPlay(int idx) { this.study.srsSyncPlay(idx); }

    public void srsSyncGrade(int idx, int rating) { this.study.srsSyncGrade(idx, rating); }

    void playReviewSentence(final String vid, final Model.Sentence s, final String label) {
        this.study.playReviewSentence(vid, s, label);
    }

    public String levelName() {
        return this.study.levelName();
    }

    public String levelDesc() {
        return this.study.levelDesc();
    }

    public void pickLevel(int lv) {
        this.study.pickLevel(lv);
    }

    public void toggleShelfShowAll() {
        this.study.toggleShelfShowAll();
    }

    public boolean levelAllowsLevel(String lv) {
        return this.study.levelAllowsLevel(lv);
    }

    public List<Model.Video> shelfVideos() {
        return this.study.shelfVideos();
    }

    public int shelfHiddenCount() {
        return this.study.shelfHiddenCount();
    }

    public List<Model.Sentence> levelSentences() {
        return this.study.levelSentences();
    }

    public void openLevelTest() {
        this.study.openLevelTest();
    }

    public void playLevelSentence(int idx) {
        this.study.playLevelSentence(idx);
    }

    public void fetchHealth() {
        this.catalog.fetchHealth();
    }

    void startLlm(final String kind, final int seq) {
        this.wordAi.startLlm(kind, seq);
    }

    public void testLlm() {
        this.wordAi.testLlm();
    }

    public String aiTag() {
        return this.wordAi.aiTag();
    }

    public void enterWordMode() {
        this.wordAi.enterWordMode();
    }

    public void exitWordMode() {
        this.wordAi.exitWordMode();
    }

    public void moveWordCursor(int d) {
        this.wordAi.moveWordCursor(d);
    }

    public void openWordByIndex(int i) {
        this.wordAi.openWordByIndex(i);
    }

    public void openWordByText(String raw, QuoteFinder.Quote ctx, String from) {
        this.wordAi.openWordByText(raw, ctx, from);
    }

    public void closeWord() {
        this.wordAi.closeWord();
    }

    public void toggleAddWord() {
        this.wordAi.toggleAddWord();
    }

    public void wordReplay() {
        this.wordAi.wordReplay();
    }

    public void openAi(String kind) {
        this.wordAi.openAi(kind);
    }

    public void closeAi() {
        this.wordAi.closeAi();
    }

    public Model.Sentence aiSentence() {
        return this.wordAi.aiSentence();
    }

    public List<AiTemplates.Sec> aiSections() {
        return this.wordAi.aiSections();
    }

    public String aiPrompt() {
        return this.wordAi.aiPrompt();
    }

    public void togglePrompt() {
        this.wordAi.togglePrompt();
    }

    public void openLoop() {
        this.wordAi.openLoop();
    }

    public void closeLoop() {
        this.wordAi.closeLoop();
    }

    public void openMenu() {
        this.wordAi.openMenu();
    }

    public void closeMenu() {
        this.wordAi.closeMenu();
    }

    public void menuItem(String key) {
        this.wordAi.menuItem(key);
    }

    public void stepLoop(String key, int d) {
        this.wordAi.stepLoop(key, d);
    }

    public void applyLoopPreset(String csv) {
        this.wordAi.applyLoopPreset(csv);
    }

    public void toggleHard(int i) {
        this.wordAi.toggleHard(i);
    }

    public int hardCheckedCount() {
        return this.wordAi.hardCheckedCount();
    }

    public void hardDone() {
        this.wordAi.hardDone();
    }

    public void listenOriginal() {
        this.playback.listenOriginal();
    }

    public void playRecording() {
        this.playback.playRecording();
    }

    public void stopRecPlayer() {
        this.playback.stopRecPlayer();
    }

    public void rerecord() {
        this.playback.rerecord();
    }

    public void compareDone() {
        this.playback.compareDone();
    }

    public void startShadow() {
        this.playback.startShadow();
    }

    void onShadowListenDone() {
        this.playback.onShadowListenDone();
    }

    boolean beginRec(String purpose) {
        return this.playback.beginRec(purpose);
    }

    public void toggleRec() {
        this.playback.toggleRec();
    }

    public boolean finishRecording() {
        return this.playback.finishRecording();
    }

    public void onRecordPermission(boolean granted) {
        this.playback.onRecordPermission(granted);
    }

    public void openVoice() {
        this.voice.openVoice();
    }

    public void closeVoice() {
        this.voice.closeVoice();
    }

    public void retryVoice() {
        this.voice.retryVoice();
    }

    void openSystemAssistantAction() {
        this.voice.openSystemAssistantAction();
    }

    public void onVoicePartial(String t) {
        this.voice.onVoicePartial(t);
    }

    public void onVoiceError(int code, String msg) {
        this.voice.onVoiceError(code, msg);
    }

    public void onVoiceResult(String text) {
        this.voice.onVoiceResult(text);
    }

    String labelOf(VoiceCommands.Cmd c) {
        return this.voice.labelOf(c);
    }

    boolean ensurePracticeQuick() {
        return this.session.ensurePracticeQuick();
    }

    boolean executeVoice(VoiceCommands.Cmd c) {
        return this.voice.executeVoice(c);
    }

    public void onDeepLink(String uri) {
        this.voice.onDeepLink(uri);
    }

    public void tap(float x, float y) {
        this.input.tap(x, y);
    }

    public void buildWordsCache() {
        this.study.buildWordsCache();
    }

    void addWordsFromSentence(Model.Sentence s, java.util.HashSet<String> seen, List<String[]> out) {
        this.study.addWordsFromSentence(s, seen, out);
    }

    public void openReal(Model.Video v) {
        this.session.openReal(v);
    }

    public void resumeLast() {
        this.session.resumeLast();
    }

    public void showPracticeFromCurrent() {
        this.session.showPracticeFromCurrent();
    }

    public boolean showAudioBanner() {
        return this.session.showAudioBanner();
    }

    public String audioNoticeText() {
        return this.session.audioNoticeText();
    }

    public void switchToPlayable() {
        this.session.switchToPlayable();
    }

    public void retryAudioStream() {
        this.session.retryAudioStream();
    }

    public void applyStartSection(Model.Video v, int idx, int sIdx, int step) {
        this.session.applyStartSection(v, idx, sIdx, step);
    }

    public void startAtSectionFromVideo(int idx) {
        this.session.startAtSectionFromVideo(idx);
    }

    public void startNextSection() {
        this.session.startNextSection();
    }

    public void toggleReviewChunk(String c) {
        this.study.toggleReviewChunk(c);
    }

    public void setF(int i) {
        this.input.setF(i);
    }

    public boolean nearest(String dir) {
        return this.input.nearest(dir);
    }

    int scrollOf(int kind) {
        return this.input.scrollOf(kind);
    }

    void setScroll(int kind, int v) {
        this.input.setScroll(kind, v);
    }

    void ensureVisible(Node n) {
        this.input.ensureVisible(n);
    }

    public void onKey(String k) {
        this.input.onKey(k);
    }

    int nearestInGroup(String group, String dir) {
        return this.input.nearestInGroup(group, dir);
    }

    void okKey() {
        this.input.okKey();
    }

    void handleBack() {
        this.input.handleBack();
    }

    void navigate(String p) {
        this.input.navigate(p);
    }

    void dispatch(Node e) {
        this.input.dispatch(e);
    }

    public void onPause() {
        this.input.onPause();
    }

    public void onDestroy() {
        this.input.onDestroy();
    }

    public void traceEvt(String partialJson) {
        this.input.traceEvt(partialJson);
    }

    public String streamState() {
        return this.input.streamState();
    }

    public String infoForPage() {
        return this.input.infoForPage();
    }

    public List<String> chunkList() {
        return this.study.chunkList();
    }

    public void traceState() {
        this.input.traceState();
    }
}
