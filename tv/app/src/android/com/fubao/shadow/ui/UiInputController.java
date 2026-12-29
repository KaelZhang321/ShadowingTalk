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
import com.fubao.shadow.core.ServerIp;
import com.fubao.shadow.core.SpatialFocus;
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

/** UiInputController —— 遥控器按键分发、方向键空间焦点、OK/返回路由与页面节点动作分发及状态日志。
 * 从原 Ui 上帝类拆出的独立协作类，通过包级门面引用（ui）读写共享会话状态。
 */
final class UiInputController {
    private final Ui ui;

    UiInputController(Ui ui) { this.ui = ui; }

    /** 把 1920×1080 设计稿坐标的点击换算为命中节点（浮层节点在列表末尾，优先命中）。 */
    public void tap(float x, float y) {
        if (ui.busyMsg != null || ui.isLoading()) return;
        for (int i = ui.nodes.size() - 1; i >= 0; i--) {
            Node n = ui.nodes.get(i);
            if (x >= n.x - 4 && x <= n.x + n.w + 4 && y >= n.y - 4 && y <= n.y + n.h + 4) {
                if (ui.foc != i) { ui.foc = i; ui.ensureVisible(n); }
                ui.traceEvt("tap\",\"action\":\"" + ui.esc(n.action) + "\",\"label\":\"" + ui.esc(n.label) + "\"");
                ui.dispatch(n);
                ui.host.invalidate(); ui.traceState();
                return;
            }
        }
    }

    public void setF(int i) {
        int n = ui.nodes.size();
        if (n == 0) { ui.foc = 0; return; }
        ui.foc = ((i % n) + n) % n;
        ui.ensureVisible(ui.nodes.get(ui.foc));
        ui.host.invalidate();
    }

    /**
     * 方向键移动焦点（几何距离：主轴 1，副轴 1.6 加权）。
     * 左右移动时先只在「同一行」里找最近的邻居，避免从筛选胶囊 / 卡片行跳到下一行的按钮；
     * 同一行到头后再在同一组（筛选胶囊 / 视频卡片）内换行或循环，保证每个按钮都能到达。
     */
    public boolean nearest(String dir) {
        int n = ui.nodes.size();
        if (n == 0) return false;
        float[] rects = new float[n * 4];
        String[] groups = new String[n], actions = new String[n];
        for (int i = 0; i < n; i++) {
            Node e = ui.nodes.get(i);
            rects[i * 4] = e.x; rects[i * 4 + 1] = e.y; rects[i * 4 + 2] = e.w; rects[i * 4 + 3] = e.h;
            groups[i] = e.group; actions[i] = e.action;
        }
        int best = SpatialFocus.findNearest(n, rects, groups, actions, Math.max(0, Math.min(ui.foc, n - 1)), dir);
        if (best >= 0) { ui.setF(best); return true; }
        return false;
    }

    int scrollOf(int kind) { return kind == 1 ? ui.pageScroll : kind == 2 ? ui.wordScroll : kind == 3 ? ui.aiScroll : 0; }

    void setScroll(int kind, int v) {
        if (kind == 1) ui.pageScroll = Math.max(0, Math.min(ui.pageMaxScroll, v));
        else if (kind == 2) ui.wordScroll = Math.max(0, Math.min(ui.wordMaxScroll, v));
        else if (kind == 3) ui.aiScroll = Math.max(0, Math.min(ui.aiMaxScroll, v));
    }

    void ensureVisible(Node n) {
        if (n.scroll == Node.SCROLL_NONE) return;
        int[] vp = n.scroll == Node.SCROLL_PAGE ? ui.vpPage : n.scroll == Node.SCROLL_WORD ? ui.vpWord : ui.vpAi;
        if (vp[1] <= vp[0]) return;
        int sc = ui.scrollOf(n.scroll);
        if (n.y < vp[0] + 6) sc -= (int) (vp[0] + 6 - n.y);
        else if (n.y + n.h > vp[1] - 6) sc += (int) (n.y + n.h - (vp[1] - 6));
        ui.setScroll(n.scroll, sc);
    }

    public void onKey(String k) {
        if (ui.busyMsg != null) return;
        // 五向遥控器基线：方向键 + OK + 返回 即可完成全部操作；
        // 「设置」键（若系统下发）打开应用内设置页；「Home」键不拦截，交还 Android 系统回电视桌面并自动暂停。
        if ("settingsKey".equals(k)) {
            if (ui.isLoading()) return;
            if ("settings".equals(ui.cur) && !ui.anyModal()) ui.openServerSetup();
            else { ui.closeAllModals(); ui.navigate("settings"); }
            ui.host.invalidate(); ui.traceState(); return;
        }
        if ("menu".equals(k)) { // 可选硬件菜单键；跟读主屏始终有可见「更多」胶囊
            if (!ui.serverSetupOpen) {
                if (ui.menuOpen) ui.closeMenu();
                else if (!ui.anyModal() && "practice".equals(ui.cur)) ui.openMenu();
            }
            ui.host.invalidate(); ui.traceState();
            return;
        }
        if (k.length() == 1 && Character.isDigit(k.charAt(0))) {
            if (ui.serverSetupOpen && ui.serverSetupEditing) {
                ui.serverSetupInput = ServerIp.onKey(ui.serverSetupInput, k);
                ui.serverSetupMsg = "";
                ui.host.invalidate(); ui.traceState();
            }
            return; // 其他页面完全忽略数字键，杜绝误按跳页或误标小节完成
        }
        if ("ok".equals(k)) { ui.okKey(); ui.host.invalidate(); ui.traceState(); return; }
        if ("back".equals(k)) { ui.handleBack(); ui.host.invalidate(); ui.traceState(); return; }
        boolean dirKey = "up".equals(k) || "down".equals(k) || "left".equals(k) || "right".equals(k);
        if (!dirKey) return;

        if (ui.anyModal()) {
            boolean moved = ui.nearest(k);
            if (!moved && ui.aiOpen && ("up".equals(k) || "down".equals(k))) {
                // AI 解析只有两个并排底部按钮：上下没有可聚焦邻居时滚动正文/提示词
                int tgt = ui.clamp(ui.aiScroll + ("down".equals(k) ? 150 : -150), 0, ui.aiMaxScroll);
                if (tgt != ui.aiScroll) { ui.aiScroll = tgt; ui.host.invalidate(); }
            }
            ui.traceState();
            return;
        }
        if ("practice".equals(ui.cur)) {
            if (ui.wordMode) {
                if ("left".equals(k)) ui.moveWordCursor(-1);
                else if ("right".equals(k)) ui.moveWordCursor(1);
                else ui.exitWordMode(); // 上下键退出选词并回到胶囊区
                ui.traceState();
                return;
            }
            if ("left".equals(k) || "right".equals(k)) {
                boolean isLeft = "left".equals(k);
                Node e = ui.nodeAt(ui.foc);
                if (e != null && "pill".equals(e.group)) {
                    int t = nearestInGroup("pill", k);
                    if (t >= 0) { ui.setF(t); ui.traceState(); return; }
                    if (isLeft) ui.prevSent(); else ui.nextSent(); // 仅胶囊行首尾横向越界切句
                    return;
                }
                ui.nearest(k); ui.traceState(); return; // 其它按钮只移焦点，不乱切句
            }
            ui.nearest(k); ui.traceState(); return; // 上下键纯空间移动，不再隐式进入选词
        }
        ui.nearest(k); ui.traceState();
    }

    /** 只在指定分组内按方向找最近节点（避免胶囊行左右移动时跳到下方按钮）。 */
    int nearestInGroup(String group, String dir) {
        int n = ui.nodes.size();
        if (n == 0) return -1;
        float[] rects = new float[n * 4];
        String[] groups = new String[n];
        for (int i = 0; i < n; i++) {
            Node e = ui.nodes.get(i);
            rects[i * 4] = e.x; rects[i * 4 + 1] = e.y; rects[i * 4 + 2] = e.w; rects[i * 4 + 3] = e.h;
            groups[i] = e.group;
        }
        return SpatialFocus.findInGroup(n, rects, groups, Math.max(0, Math.min(ui.foc, n - 1)), group, dir);
    }

    void okKey() {
        if (ui.loading) { return; }
        if (ui.loadFailed) {
            Node e0 = ui.nodeAt(ui.foc);
            if (e0 != null && "baseCloud".equals(e0.action)) ui.api.clearBase();
            ui.startCatalog(); return;
        }
        Node e = ui.nodeAt(ui.foc);
        if (e == null) return;
        boolean modal = ui.anyModal();
        if ("practice".equals(ui.cur) && ui.wordMode && !modal) {
            if ("enterWord".equals(e.action)) { ui.exitWordMode(); return; }
            ui.openWordByIndex(ui.wIdx);
            return;
        }
        ui.dispatch(e);
    }

    void handleBack() {
        if (ui.closeTopModal()) return;
        if ("practice".equals(ui.cur) && ui.wordMode) { ui.exitWordMode(); return; }
        if ("practice".equals(ui.cur)) {
            if (ui.P.recording) { ui.finishRecording(); return; }
            ui.shadowPending = false;
            ui.saveLast();
            ui.show(ui.tvNav.backFromPractice());   // 1 次返回回到真实来源（语料册原卡片位置 / 句子清单 / 视频地图）
            return;
        }
        if ("section".equals(ui.cur)) { ui.show("video"); return; }
        if ("video".equals(ui.cur)) { ui.show("shelf"); return; }
        if ("home".equals(ui.cur)) {
            // 电视规范防误触退出：2.5 秒内连按两次返回才退出
            if (ui.tvNav.shouldExitHome(ui.now())) ui.host.exitApp();
            else { ui.toast("再按一次 ‹返回› 退出鹦鹉跟读"); ui.host.invalidate(); ui.traceState(); }
            return;
        }
        if ("shelf".equals(ui.cur)) { ui.show("home"); return; }
        if ("hard".equals(ui.cur) || "compare".equals(ui.cur)) { ui.show("practice"); return; }
        if ("review".equals(ui.cur) || "listen".equals(ui.cur) || "level".equals(ui.cur)) { ui.show("home"); return; }
        ui.show("home");
    }

    void navigate(String p) {
        if (p == null) return;
        if ("practice".equals(p)) {
            if ("practice".equals(ui.cur)) {
                ui.closeAllModals();
                ui.foc = 1;
                ui.host.invalidate(); ui.traceState();
                return;
            }
            ui.showPracticeFromCurrent(); return;
        }
        if ("listen".equals(p)) { ui.openListen(); return; }
        if ("level".equals(p)) { ui.openLevelTest(); return; }
        if ("review".equals(p)) { if (ui.corpus == null) return; ui.show("review"); return; }
        if ("video".equals(p) || "section".equals(p)) {
            if (ui.curVideo == null) return;
            final String dest = p;
            ui.fetchVideoThen(ui.curVideo.id, new Runnable() {
                @Override public void run() {
                    if ("video".equals(dest)) ui.show("video");
                    else { ui.ensureSec(); ui.show("section"); }
                }
            });
            return;
        }
        if ("hard".equals(p) || "compare".equals(p) || "summary".equals(p)) {
            if (ui.curSents.length == 0) return;
            if ("hard".equals(p)) ui.initHardChecked();
            if ("compare".equals(p) && ui.lastScore == null) { ui.toast("还没有评分：进入跟读主屏按「跟读」录一遍即可评分"); return; }
            ui.show(p);
            return;
        }
        if (ui.corpus == null) return;
        ui.show(p);
    }

    void dispatch(Node e) {
        String a = e.action;
        switch (a) {
            case "subFocus":
            case "primary": ui.handlePrimary(); break;
            case "resume": ui.resumeLast(); break;
            case "today": ui.startNextSection(); break;
            case "shelf": ui.show("shelf"); break;
            case "video": ui.show("video"); break;
            case "words": ui.show("words"); break;
            case "stats": ui.show("stats"); break;
            case "settings": ui.show("settings"); break;
            case "serverSetup": ui.openServerSetup(); break;
            case "home": ui.show("home"); break;
            case "openReal": {
                Model.Video v = ui.corpus == null ? null : ui.corpus.byId(e.data);
                if (v != null) ui.openReal(v);
                break;
            }
            case "filterSrc": ui.shelfSrc = e.data; ui.pageScroll = 0; ui.host.invalidate(); ui.traceState(); break;
            case "filterLevel": {
                if (!Shelf.ALL.equals(e.data) && !ui.levelAllowsLevel(e.data)) {
                    ui.toast("当前「" + ui.levelName() + "」隐藏了 " + e.data + "：在「听力自测定级」里切档位或点「显示全部难度」");
                    break;
                }
                ui.shelfLevel = e.data; ui.pageScroll = 0; ui.host.invalidate(); ui.traceState(); break;
            }
            case "filterDur": ui.shelfDur = e.data; ui.pageScroll = 0; ui.host.invalidate(); ui.traceState(); break;
            case "filterTopic": ui.shelfTopic = e.data; ui.pageScroll = 0; ui.host.invalidate(); ui.traceState(); break;
            case "filterAudio": ui.shelfOnlyPlayable = Shelf.PLAYABLE.equals(e.data); ui.pageScroll = 0; ui.host.invalidate(); ui.traceState(); break;
            case "switchPlayable": ui.switchToPlayable(); break;
            case "retryAudio": ui.retryAudioStream(); break;
            case "levelTest": ui.openLevelTest(); break;
            case "levelPick": ui.pickLevel(ui.parseInt(e.data, 1)); break;
            case "levelPlay": ui.playLevelSentence(ui.parseInt(e.data, 0)); break;
            case "shelfAll": ui.toggleShelfShowAll(); break;
            case "levelBack": ui.show("home"); break;
            case "review":
            case "reviewOpen": ui.show("review"); break;
            case "reviewPlay": ui.playReviewItem(ui.parseInt(e.data, 0)); break;
            case "reviewKnow": ui.reviewKnow(ui.parseInt(e.data, 0)); break;
            case "reviewForgot": ui.reviewForgot(ui.parseInt(e.data, 0)); break;
            case "reviewSourceToggle": ui.toggleReviewSource(); break;
            case "srsSyncRefresh": ui.fetchSrsSync(); break;
            case "srsSyncPlay": ui.srsSyncPlay(ui.parseInt(e.data, 0)); break;
            case "srsSyncForgot": ui.srsSyncGrade(ui.parseInt(e.data, 0), 1); break;
            case "srsSyncHard": ui.srsSyncGrade(ui.parseInt(e.data, 0), 2); break;
            case "srsSyncGood": ui.srsSyncGrade(ui.parseInt(e.data, 0), 3); break;
            case "reviewBack": ui.show("home"); break;
            case "listen": ui.openListen(); break;
            case "listenToggle": ui.toggleListen(); break;
            case "listenNextSec": ui.listenNextSec(); break;
            case "listenPractice": ui.show("practice"); break;
            case "listenHome": ui.show("home"); break;
            case "llmTest": ui.testLlm(); break;
            case "baseCloud": ui.applyServerBase(OnlineApi.CLOUD_BASE, false); break;
            case "baseScan": ui.scanLanBase(); break;
            case "baseEdit":
                ui.serverSetupEditing = true;
                ui.serverSetupInput = ServerIp.prefillFromBase(ui.api.base());
                ui.serverSetupMsg = "";
                ui.foc = 13; // 预填当前 IP，焦点默认落在「保存并校验连接」（键盘 12 个键之后右侧第 2 个按钮）
                break;
            case "srvKey":
                ui.serverSetupInput = ServerIp.onKey(ui.serverSetupInput, e.data);
                ui.serverSetupMsg = "";
                break;
            case "baseCommit": ui.commitServerInput(); break;
            case "baseCancelEdit":
                ui.serverSetupEditing = false; ui.serverSetupInput = ""; ui.serverSetupMsg = ""; ui.foc = 2;
                break;
            case "baseClose": ui.serverSetupOpen = false; break;
            case "pickSeg": {
                int idx = ui.parseInt(e.data, 0);
                ui.startAtSectionFromVideo(idx);
                break;
            }
            case "startCurrentSeg": {
                if (ui.curVideo == null) break;
                final String vid = ui.curVideo.id; final int idx = ui.secIdx;
                ui.fetchVideoThen(vid, new Runnable() {
                    @Override public void run() {
                        Model.Video full = ui.corpus.byId(vid);
                        if (full == null) return;
                        ui.applyStartSection(full, idx, 0, 0);
                    }
                });
                break;
            }
            case "openSection": {
                if (ui.curVideo == null) break;
                ui.fetchVideoThen(ui.curVideo.id, new Runnable() {
                    @Override public void run() { ui.ensureSec(); ui.show("section"); }
                });
                break;
            }
            case "pickSentence": {
                int i = ui.parseInt(e.data, 0);
                ui.applyStartSection(ui.curVideo, ui.secIdx, i, 0);
                break;
            }
            case "startSecBtn": ui.applyStartSection(ui.curVideo, ui.secIdx, ui.P.s, 0); break;
            case "replay": ui.replay(); break;
            case "prev": ui.prevSent(); break;
            case "reload":
            case "retry": ui.startCatalog(); break;
            case "shadow": ui.startShadow(); break;
            case "menuOpen": ui.openMenu(); break;
            case "menuClose": ui.closeMenu(); break;
            case "menuItem": ui.menuItem(e.data); break;
            case "voiceOpen": ui.openVoice(); break;
            case "voiceExample": ui.onVoiceResult(e.data); break;
            case "voiceClose": ui.closeVoice(); break;
            case "voiceRetry": ui.retryVoice(); break;
            case "voiceSystem": ui.openSystemAssistantAction(); break;
            case "cc": ui.toggleCC(); break;
            case "speed": ui.toggleSpeed(); break;
            case "record": ui.toggleRec(); break;
            case "next": ui.nextSent(); break;
            case "loopRow":
            case "loopOpen": ui.openLoop(); break;
            case "loopDec": ui.stepLoop(e.data, -1); break;
            case "loopInc": ui.stepLoop(e.data, 1); break;
            case "loopPreset": ui.applyLoopPreset(e.data); break;
            case "loopClose": ui.closeLoop(); break;
            case "enterWord": ui.enterWordMode(); break;
            case "aiWord": ui.openAi("word"); break;
            case "aiSent": ui.openAi("sent"); break;
            case "addWord": ui.toggleAddWord(); break;
            case "wordReplay": ui.wordReplay(); break;
            case "wordClose": ui.closeWord(); break;
            case "wordJump": ui.openWordByText(e.data, null, ui.wordFrom); break;
            case "aiPrompt": ui.togglePrompt(); break;
            case "aiBack": ui.closeAi(); break;
            case "aiCloseAll": {
                ui.closeAi(); if (ui.wordOpen) ui.closeWord();
                ui.wordMode = false; ui.foc = 0;
                ui.host.invalidate(); ui.traceState();
                break;
            }
            case "chunk": ui.toggleReviewChunk(e.data); break;
            case "summaryNext": ui.startNextSection(); break;
            case "summaryHome": ui.show("home"); break;
            case "mark": ui.toggleHard(ui.parseInt(e.data, 0)); break;
            case "hardDone": ui.hardDone(); break;
            case "cmpListen": ui.listenOriginal(); break;
            case "cmpPlayRec": ui.playRecording(); break;
            case "cmpRerecord":
            case "scoreAgain": ui.rerecord(); break;
            case "cmpDone": ui.compareDone(); break;
            case "wordTab": ui.wordsTab = ui.parseInt(e.data, 0); ui.pageScroll = 0; ui.host.invalidate(); ui.traceState(); break;
            case "openWordItem": ui.openWordByText(e.data, null, "words"); break;
            default: break;
        }
    }

    public void onPause() {
        if (ui.P.playing && !ui.P.paused && "practice".equals(ui.cur)) {
            ui.P.elapsedMs = (ui.now() - ui.anchorUptime) * (double) ui.P.speed;
            ui.P.playing = false; ui.P.paused = true;
        }
        if ("listen".equals(ui.cur) && ui.listenOn && !ui.listenPaused) {
            ui.listenElapsedMs = Math.max(0, ui.now() - ui.anchorUptime);
            ui.listenPaused = true;
            ui.listenFocusPause();
        }
        ui.shadowPending = false;
        ui.player.pause();
        ui.stopRecPlayer();
        if (ui.P.recording && ui.recorder.isRunning()) ui.finishRecording();
        if (ui.voiceOpen || ui.voiceListening) {
            ui.voiceOpen = false; ui.voiceListening = false; ui.voicePartial = "";
            ui.host.stopVoiceRecognition();
        }
        ui.aiReqSeq++; ui.llmBusy = false;
        ui.saveLast();
    }

    public void onDestroy() {
        ui.gen++; ui.epoch++; ui.streamReq++;
        if ("listen".equals(ui.cur)) ui.flushListenFocus();
        if (ui.voiceOpen || ui.voiceListening) ui.host.stopVoiceRecognition();
        ui.player.release();
        ui.stopRecPlayer();
        ui.recorder.abort();
        ui.api.shutdown();
        ui.thumbs.shutdown();
        ui.saveLoopCfg(); ui.saveVocab(); ui.saveProgress();
    }

    /** partialJson 形如：事件名\",\"k\":v（自动包成 {"evt":"事件名","k":v} 合法 JSON，供 logcat 自动化解析）。 */
    public void traceEvt(String partialJson) {
        Log.i(ui.TAG, "EVT {\"evt\":\"" + partialJson + "}");
    }

    public String streamState() {
        if (ui.streamPreparing) return "preparing";
        if (ui.streamReady) return "ready";
        if (ui.streamFailed) return "failed";
        return "idle";
    }

    public String infoForPage() {
        switch (ui.cur) {
            case "home": return "videos=" + (ui.corpus == null ? 0 : ui.corpus.videos.size()) + " vocab=" + ui.vocab.size() + " done=" + ui.progress.totalDoneSections()
                    + " level=" + ui.userLevel + " wk=" + ui.progress.thisWeekDays(ui.todayDays()) + "/" + Progress.WEEK_TARGET
                    + " planWeek=" + ui.progress.planWeek(ui.todayDays()) + " todayMin=" + ui.progress.todayMinutes(ui.todayDays())
                    + " reviewN=" + ui.progress.reviewCount() + " reviewDue=" + ui.reviewDueCount();
            case "shelf": return "src=" + ui.shelfSrc + " level=" + ui.shelfLevel + " dur=" + ui.shelfDur + " topic=" + ui.shelfTopic
                    + " count=" + ui.shelfVideos().size() + " hidden=" + ui.shelfHiddenCount() + " userLevel=" + ui.userLevel + " shelfAll=" + ui.shelfShowAll
                    + " onlyPlayable=" + ui.shelfOnlyPlayable + " playableTotal=" + (ui.corpus != null ? Shelf.playableCount(ui.corpus) : 0);
            case "video": return "segs=" + (ui.curVideo == null ? 0 : ui.curVideo.sections.length) + " rests=" + (ui.curVideo == null ? 0 : ui.curVideo.restSections.length)
                    + " secIdx=" + ui.secIdx + " loaded=" + ui.isVideoLoaded(ui.curVideo);
            case "section": return "sec=" + ui.secIdx + " sents=" + ui.curSents.length + " ps=" + ui.P.s;
            case "practice": return "s=" + (ui.P.s + 1) + "/" + ui.curSents.length + " elapsedMs=" + Math.round(ui.P.elapsedMs) + " resolveMs=" + ui.audioResolveMs
                    + " prepareMs=" + ui.audioPrepareMs + " firstAudioMs=" + ui.firstAudioMs + " streamErr=" + (ui.streamErr == null ? "" : ui.streamErr.replace(' ', '_'))
                    + " recOk=" + (ui.lastRec != null && ui.lastRec.ok) + " recMs=" + (ui.lastRec != null ? ui.lastRec.durMs : 0)
                    + " shadow=" + (ui.shadowPending ? 1 : 0) + " recPurpose=" + ui.recPurpose + " score=" + (ui.lastScore == null ? -1 : ui.lastScore.total)
                    + " quick=" + (ui.P.quick ? 1 : 0) + " stepNo=" + ui.P.stepNo() + "/" + ui.P.stepTotal() + " stepName=" + ui.stepLabel(ui.P.step)
                    + " audioPlayable=" + (ui.curVideo == null || ui.curVideo.audioPlayable) + " audioWarn=" + (ui.showAudioBanner() ? 1 : 0)
                    + " origin=" + ui.tvNav.backFromPractice();
            case "hard": return "items=" + ui.hardCount + " checked=" + ui.hardCheckedCount();
            case "compare": return "recOk=" + (ui.lastRec != null && ui.lastRec.ok) + " recMs=" + (ui.lastRec != null ? ui.lastRec.durMs : 0)
                    + " onsetMs=" + (ui.lastRec != null ? ui.lastRec.onsetMs : -1) + " pauseRatio=" + (ui.lastRec != null ? String.format(java.util.Locale.US, "%.2f", ui.lastRec.pauseRatio) : "0")
                    + " env=" + (ui.lastRec != null && ui.lastRec.env != null ? ui.lastRec.env.length : 0)
                    + " score=" + (ui.lastScore == null ? -1 : ui.lastScore.total) + " valid=" + (ui.lastScore != null && ui.lastScore.valid)
                    + " grade=" + (ui.lastScore == null ? "" : ui.lastScore.grade)
                    + " rhythm=" + (ui.lastScore == null ? -1 : ui.lastScore.rhythm) + " complete=" + (ui.lastScore == null ? -1 : ui.lastScore.complete)
                    + " fluency=" + (ui.lastScore == null ? -1 : ui.lastScore.fluency) + " volume=" + (ui.lastScore == null ? -1 : ui.lastScore.volume)
                    + " onset=" + (ui.lastScore == null ? -1 : ui.lastScore.onset) + " purpose=" + ui.recPurpose
                    + " recWpm=" + (ui.lastScore == null ? 0 : ui.lastScore.recWpm) + " pauseCount=" + (ui.lastScore == null ? 0 : ui.lastScore.pauseCount)
                    + " quick=" + (ui.P.quick ? 1 : 0) + " baselines=" + ui.progress.baselines().size();
            case "summary": return "chunks=" + ui.chunkList().size() + " reviewed=" + ui.progress.reviewCount() + " due=" + ui.reviewDueCount()
                    + " done=" + (ui.curVideo == null ? 0 : ui.progress.doneCount(ui.curVideo.id));
            case "stats": return "focusSec=" + ui.progress.totalFocusSec() + " doneSecs=" + ui.progress.totalDoneSections() + " streak=" + ui.progress.streak(ui.todayDays())
                    + " wk=" + ui.progress.thisWeekDays(ui.todayDays()) + " planWeek=" + ui.progress.planWeek(ui.todayDays())
                    + " reviewN=" + ui.progress.reviewCount() + " reviewDue=" + ui.reviewDueCount()
                    + " baseN=" + ui.progress.baselines().size()
                    + " baseWpm=" + (ui.progress.latestBaseline() == null ? 0 : ui.progress.latestBaseline().wpm)
                    + " basePauses=" + (ui.progress.latestBaseline() == null ? 0 : ui.progress.latestBaseline().pauses)
                    + " prevWpm=" + (ui.progress.previousBaseline() == null ? 0 : ui.progress.previousBaseline().wpm);
            case "settings": return "deckMs=" + ui.deckMs + " corpusMs=" + ui.corpusMs + " prepareMs=" + ui.audioPrepareMs + " resolveMs=" + ui.audioResolveMs
                    + " firstAudioMs=" + ui.firstAudioMs + " drawMs=" + ui.lastDrawMs + " maxDrawMs=" + ui.maxDrawMs + " frames=" + ui.drawFrames
                    + " streamErrCnt=" + ui.streamErrorCount + " recCount=" + ui.recCount + " micErr=" + (ui.micErr == null ? "" : ui.micErr.replace(' ', '_'))
                    + " voice=" + ui.voiceTries + "/" + ui.voiceOks + " base=" + ui.api.base()
                    + " llm=" + (ui.llmConfigured ? 1 : 0) + " llmModel=" + ui.llmModel + " llmHost=" + ui.llmHost + " llmTestMs=" + ui.llmTestMs
                    + " serverVer=" + ui.llmVersion + " llmBusy=" + ui.llmBusy;
            case "words": return "tab=" + ui.wordsTab + " items=" + ui.wordsItemsShown + " total=" + ui.wordsTotal + " vocab=" + ui.vocab.size();
            case "review": {
                ReviewQueue.Item f0 = ui.progress.reviewCount() == 0 ? null : ui.reviewItems().get(0);
                return "items=" + ui.progress.reviewCount() + " due=" + ui.reviewDueCount() + " shown=" + ui.reviewItems().size()
                        + " stage0=" + (ui.progress.reviewCount() == 0 ? 0 : 1)
                        + " firstDue=" + (f0 == null ? 0 : f0.dueDay - ui.todayDays())
                        + " firstStage=" + (f0 == null ? -1 : f0.stage);
            }
            case "listen": return "vid=" + (ui.curVideo == null ? "" : ui.curVideo.id) + " sec=" + ui.secIdx + " s=" + ui.listenS + "/" + ui.curSents.length
                    + " on=" + ui.listenOn + " paused=" + ui.listenPaused + " stream=" + ui.streamState() + " todayMin=" + ui.progress.todayMinutes(ui.todayDays());
            case "level": return "userLevel=" + ui.userLevel + " sents=" + ui.levelSentences().size() + " shelfAll=" + ui.shelfShowAll;
            default: return "";
        }
    }

    public void traceState() {
        StringBuilder b = new StringBuilder(512);
        b.append("STATE {\"page\":\"").append(ui.esc(ui.cur)).append("\",\"foc\":").append(ui.foc).append(",\"n\":").append(ui.nodes.size());
        Node f = ui.nodeAt(ui.foc);
        b.append(",\"fl\":\"").append(ui.esc(f == null ? "" : f.label)).append("\",\"fa\":\"").append(ui.esc(f == null ? "" : f.action)).append("\"");
        if (ui.cachedNodesEpoch != ui.nodesEpoch) {
            StringBuilder nb = new StringBuilder(1024), nc = new StringBuilder(512);
            nb.append('['); nc.append('{');
            for (int i = 0; i < ui.nodes.size() && i < 160; i++) { if (i > 0) nb.append(','); nb.append('"').append(ui.esc(ui.nodes.get(i).action)).append('"'); }
            nb.append(']');
            java.util.LinkedHashMap<String, Integer> nm = new java.util.LinkedHashMap<String, Integer>();
            for (int i = 0; i < ui.nodes.size(); i++) {
                String a = ui.nodes.get(i).action;
                Integer c = nm.get(a);
                nm.put(a, c == null ? 1 : c + 1);
            }
            boolean firstNa = true;
            for (java.util.Map.Entry<String, Integer> en : nm.entrySet()) {
                if (!firstNa) nc.append(',');
                firstNa = false;
                nc.append('"').append(ui.esc(en.getKey())).append("\":").append(en.getValue());
            }
            nc.append('}');
            ui.cachedNaJson = nb.toString(); ui.cachedNacJson = nc.toString(); ui.cachedNodesEpoch = ui.nodesEpoch;
        }
        b.append(",\"na\":").append(ui.cachedNaJson);
        b.append(",\"nac\":").append(ui.cachedNacJson);
        b.append(",\"modal\":\"").append(ui.modalName()).append("\"");
        b.append(",\"serverEdit\":").append(ui.serverSetupEditing).append(",\"serverInput\":\"").append(ui.esc(ui.serverSetupInput)).append("\"");
        b.append(",\"menu\":").append(ui.menuOpen).append(",\"voice\":").append(ui.voiceOpen).append(",\"listening\":").append(ui.voiceListening);
        b.append(",\"voiceText\":\"").append(ui.esc(ui.voiceText)).append("\",\"voiceErr\":\"").append(ui.esc(ui.voiceErr)).append("\"");
        b.append(",\"score\":").append(ui.lastScore == null ? -1 : ui.lastScore.total).append(",\"scoreValid\":").append(ui.lastScore != null && ui.lastScore.valid);
        b.append(",\"shadow\":").append(ui.shadowPending).append(",\"recPurpose\":\"").append(ui.esc(ui.recPurpose)).append("\"");
        b.append(",\"wordMode\":").append(ui.wordMode).append(",\"wIdx\":").append(ui.wIdx);
        b.append(",\"word\":\"").append(ui.esc(ui.wordKey)).append("\",\"raw\":\"").append(ui.esc(ui.wordInfo == null ? "" : ui.wordInfo.raw)).append("\"");
        b.append(",\"ctx\":").append(ui.wordCtx != null && ui.wordCtx.s != null ? 1 : 0);
        b.append(",\"vocab\":").append(ui.vocab.size());
        b.append(",\"aiKind\":\"").append(ui.aiKind).append("\",\"aiRevealed\":").append(ui.aiRevealed).append(",\"aiSecs\":").append(ui.aiOpen ? ui.aiSections().size() : 0);
        b.append(",\"prompt\":").append(ui.aiShowPrompt);
        b.append(",\"loops\":\"").append(ui.loopCfg.csv()).append("\",\"total\":").append(ui.loopCfg.total());
        b.append(",\"step\":").append(ui.P.step).append(",\"repeat\":").append(ui.P.repeat).append(",\"s\":").append(ui.P.s);
        b.append(",\"playing\":").append(ui.P.playing).append(",\"paused\":").append(ui.P.paused).append(",\"cc\":").append(ui.P.cc);
        b.append(",\"speed\":").append(String.format(java.util.Locale.US, "%.1f", ui.P.speed)).append(",\"recording\":").append(ui.P.recording);
        b.append(",\"stream\":\"").append(ui.streamState()).append("\",\"busy\":\"").append(ui.busyMsg != null ? "1" : "").append("\"");
        b.append(",\"loading\":").append(ui.loading ? 1 : ui.loadFailed ? 2 : 0);
        b.append(",\"err\":\"").append(ui.esc(ui.lastNetErr)).append("\"");
        // v1.2.0 新功能状态（供实机 e2e 断言）
        b.append(",\"quick\":").append(ui.P.quick).append(",\"stepTotal\":").append(ui.P.stepTotal()).append(",\"stepNo\":").append(ui.P.stepNo());
        b.append(",\"listenOn\":").append(ui.listenOn).append(",\"listenPaused\":").append(ui.listenPaused).append(",\"listenS\":").append(ui.listenS);
        b.append(",\"reviewN\":").append(ui.progress.reviewCount()).append(",\"reviewDue\":").append(ui.reviewDueCount());
        b.append(",\"userLevel\":").append(ui.userLevel).append(",\"shelfAll\":").append(ui.shelfShowAll);
        Progress.Baseline lb = ui.progress.latestBaseline();
        b.append(",\"wk\":").append(ui.progress.thisWeekDays(ui.todayDays())).append(",\"planWeek\":").append(ui.progress.planWeek(ui.todayDays()));
        b.append(",\"baseN\":").append(ui.progress.baselines().size()).append(",\"baseWpm\":").append(lb == null ? 0 : lb.wpm)
                .append(",\"basePauses\":").append(lb == null ? 0 : lb.pauses);
        b.append(",\"llm\":").append(ui.llmConfigured).append(",\"llmModel\":\"").append(ui.esc(ui.llmModel)).append("\",\"llmBusy\":").append(ui.llmBusy);
        b.append(",\"aiSrc\":\"").append(ui.esc(ui.aiSource)).append("\",\"aiModel\":\"").append(ui.esc(ui.aiModel)).append("\",\"aiErr\":\"").append(ui.esc(ui.shortTxt(ui.aiError, 80))).append("\"");
        b.append(",\"info\":\"").append(ui.esc(ui.infoForPage())).append("\"}");
        Log.i(ui.TAG, b.toString());
    }
}
