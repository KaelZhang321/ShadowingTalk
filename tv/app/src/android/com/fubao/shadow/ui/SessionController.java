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

/** SessionController —— 课程开课、页面会话切换、返回目标、小节推进与可播放换课。
 * 从原 Ui 上帝类拆出的独立协作类，通过包级门面引用（ui）读写共享会话状态。
 */
final class SessionController {
    private final Ui ui;

    SessionController(Ui ui) { this.ui = ui; }

    public void saveLast() {
        if (ui.curVideo == null) return;
        ui.progress.last.vid = ui.curVideo.id;
        ui.progress.last.sec = ui.secIdx;
        ui.progress.last.s = Math.max(0, ui.P.s);
        ui.progress.last.step = Math.max(0, ui.P.step);
        ui.saveProgress();
    }

    public void show(String p) {
        if (p == null) return;
        final String prevPage = ui.cur;
        if ("shelf".equals(prevPage) && !"shelf".equals(p)) {
            Node sf = ui.nodeAt(ui.foc);
            ui.tvNav.saveShelfPos(ui.pageScroll, sf == null ? "" : sf.action, sf == null ? "" : sf.data);
        }
        if (!"home".equals(p)) ui.tvNav.resetExitConfirm();
        boolean wasPractice = "practice".equals(ui.cur);
        boolean wasListen = "listen".equals(ui.cur);
        if ("practice".equals(p)) ui.epoch++;
        ui.closeAllModals();
        ui.shadowPending = false;
        if (!"practice".equals(p)) ui.pendingVoice = null;
        if (wasPractice && !"practice".equals(p)) {
            ui.saveLast();
            if (ui.practiceEnteredAt > 0) {
                int secs = (int) ((ui.now() - ui.practiceEnteredAt) / 1000);
                if (secs > 0) { ui.progress.addFocus(ui.today(), secs); ui.saveProgress(); }
                ui.practiceEnteredAt = 0;
            }
            ui.stopAudioInternal();
            ui.wordMode = false;
            if (ui.recorder.isRunning()) { ui.recorder.abort(); ui.P.recording = false; }
        }
        if (wasListen && !"listen".equals(p)) {
            ui.flushListenFocus();
            ui.listenOn = false; ui.listenPaused = false;
            if (ui.player.isPrepared()) ui.player.pause();
        }
        ui.cur = p; ui.foc = 0; ui.pageScroll = 0; ui.pageMaxScroll = 0;
        ui.stopRecPlayer();
        ui.oneShotUntil = 0;
        if ("practice".equals(p)) {
            if (!wasPractice) ui.tvNav.noteEnterPractice(prevPage);
            ui.ensureSec();
            ui.P.resetForStep();
            ui.P.cc = Steps.CC[ui.P.step];
            ui.P.recording = false;
            ui.practiceEnteredAt = ui.now();
            ui.epoch++;
            ui.gen++;
            ui.foc = 1;
            if (ui.curVideo != null && !ui.curVideo.audioPlayable) {
                // 无音频提示卡首按钮「换一门可播放课程」：在节点重建后按 action 定位，避免新增按钮导致下标偏移
                ui.pendingFocusAction = "switchPlayable"; ui.pendingFocusData = ""; ui.pendingFocusScroll = 0;
            }
            ui.host.invalidate();
            ui.traceState();
            ui.startStep();
            if (ui.pendingVoice != null) {
                final VoiceCommands.Cmd pc = ui.pendingVoice;
                ui.pendingVoice = null;
                ui.host.postDelayed(new Runnable() {
                    @Override public void run() { if ("practice".equals(ui.cur)) ui.executeVoice(pc); }
                }, 80);
            }
            return;
        }
        if ("listen".equals(p)) {
            ui.ensureSec();
            ui.listenOn = false; ui.listenPaused = false; ui.listenS = 0; ui.listenElapsedMs = 0;
            ui.listenFocusAccumMs = 0; ui.listenFocusFrom = 0;
            ui.foc = 0;
            ui.host.invalidate();
            ui.traceState();
            ui.toggleListen();   // 进入泛听页即开始连续播放
            return;
        }
        if ("video".equals(p)) {
            ui.ensureSec();
            ui.foc = ui.curVideo == null ? 0 : ui.clamp(ui.secIdx, 0, Math.max(0, ui.curVideo.sections.length - 1));
        } else if ("section".equals(p)) {
            ui.ensureSec();
            ui.foc = ui.curSents.length > 0 ? ui.clamp(ui.P.s, 0, ui.curSents.length - 1) : 0;
        } else if ("hard".equals(p)) {
            ui.initHardChecked(); ui.foc = 0;
        } else if ("compare".equals(p)) {
            ui.foc = 2;
        } else if ("summary".equals(p)) {
            if (ui.curVideo != null) { ui.progress.markDone(ui.curVideo.id, ui.secIdx); ui.saveProgress(); }
            ui.foc = 0;
        } else if ("level".equals(p)) {
            ui.foc = ui.userLevel >= 1 ? ui.clamp(ui.userLevel - 1, 0, 2) : 0;
        } else if ("review".equals(p)) {
            ui.foc = 0;
        } else if ("shelf".equals(p) && ui.tvNav.shouldRestoreShelfFrom(prevPage)) {
            // 从课程子页返回语料册：下一帧节点建好后恢复到离开前的滚动与焦点卡片
            ui.pendingFocusScroll = ui.tvNav.shelfScroll();
            ui.pendingFocusAction = ui.tvNav.shelfAction();
            ui.pendingFocusData = ui.tvNav.shelfData();
            ui.pageScroll = ui.pendingFocusScroll;
        }
        ui.host.invalidate();
        ui.traceState();
    }

    /** 由 Pages.draw 在节点重建后调用：把延迟恢复的焦点卡片定位到节点列表并确保可见。 */
    public void applyPendingFocus(List<Node> list) {
        if (ui.pendingFocusAction == null) return;
        String wantA = ui.pendingFocusAction, wantD = ui.pendingFocusData;
        ui.pendingFocusAction = null; ui.pendingFocusData = null;
        ui.pageScroll = Math.max(0, ui.pendingFocusScroll);
        for (int i = 0; i < list.size(); i++) {
            Node n = list.get(i);
            if (wantA.equals(n.action) && (wantD.length() == 0 || wantD.equals(n.data))) {
                ui.foc = i;
                ui.ensureVisible(n);
                break;
            }
        }
    }

    /** 在「更多」菜单 / 语音「快练」里切换：完整七步法 ⇄ 快练 3 步。 */
    public void toggleQuickMode() {
        if (!"practice".equals(ui.cur) || ui.curSents.length == 0) return;
        ui.gen++; ui.epoch++;
        ui.shadowPending = false; ui.replayOnce = false;
        if (ui.P.quick) {
            ui.P.reset(ui.P.s, 0);
            ui.saveLast();
            ui.toast("已切回完整七步法 · 从第 1 步「盲听」开始");
        } else {
            ui.P.resetQuick(ui.P.s);
            ui.saveLast();
            ui.toast("快练 3 步：盲听 → 同步朗读 → 录音对比（时间紧时用）");
        }
        ui.traceEvt("quick_toggle\",\"quick\":" + ui.P.quick + ",\"s\":" + ui.P.s);
        ui.host.invalidate(); ui.traceState();
        ui.startStep();
    }

    boolean ensurePracticeQuick() {
        if ("practice".equals(ui.cur)) return true;
        if (ui.curVideo != null && ui.isVideoLoaded(ui.curVideo) && ui.curSents != null && ui.curSents.length > 0) {
            ui.show("practice");
            return "practice".equals(ui.cur);
        }
        ui.showPracticeFromCurrent();
        ui.toast("正在进入跟读主屏… 进入后再试一次该指令");
        return false;
    }

    public void openReal(Model.Video v) {
        if (v == null) return;
        final String vid = v.id;
        ui.fetchVideoThen(vid, new Runnable() {
            @Override public void run() {
                Model.Video full = ui.corpus.byId(vid);
                if (full == null) return;
                ui.applyStartSection(full, 0, 0, 0);
                ui.toast("开练 · " + Fmt.capFirst(full.title).substring(0, Math.min(30, Fmt.capFirst(full.title).length())) + " · 小节 1");
            }
        });
    }

    public void resumeLast() {
        if (ui.corpus == null || ui.corpus.videos.isEmpty()) return;
        Model.Video v = ui.progress.hasLast() ? ui.corpus.byId(ui.progress.last.vid) : null;
        if (v == null) v = ui.corpus.videos.get(0);
        final String vid = v.id;
        ui.fetchVideoThen(vid, new Runnable() {
            @Override public void run() {
                Model.Video full = ui.corpus.byId(vid);
                if (full == null) return;
                ui.curVideo = full;
                ui.secIdx = ui.clamp(ui.progress.hasLast() ? ui.progress.last.sec : 0, 0, Math.max(0, full.sections.length - 1));
                ui.ensureSec();
                ui.P.reset(ui.progress.hasLast() ? ui.clamp(ui.progress.last.s, 0, Math.max(0, ui.curSents.length - 1)) : 0,
                        ui.progress.hasLast() ? ui.clamp(ui.progress.last.step, 0, 6) : 0);
                ui.P.cc = Steps.CC[ui.P.step];
                ui.show("practice");
            }
        });
    }

    public void showPracticeFromCurrent() {
        if (ui.curVideo == null) { ui.resumeLast(); return; }
        if ("practice".equals(ui.cur)) return;
        final String vid = ui.curVideo.id;
        ui.fetchVideoThen(vid, new Runnable() {
            @Override public void run() { ui.ensureSec(); if (!"practice".equals(ui.cur)) ui.show("practice"); }
        });
    }

    /** 跟读主屏是否展示「无音频源 / 取流失败」提示卡（可换一门可播放课程或重试）。 */
    public boolean showAudioBanner() {
        return ui.curVideo != null && (!ui.curVideo.audioPlayable || ui.streamFailed);
    }

    /** 无音频 / 取流失败的中文友好说明（不暴露 what=1 extra=-1004 或裸 HTTP 码）。 */
    public String audioNoticeText() {
        if (ui.streamAudioUnavailable || (ui.curVideo != null && !ui.curVideo.audioPlayable)) {
            return "云服务器无法访问 YouTube，且本课程未映射 B 站音频；字幕可正常看，原声暂不可播。";
        }
        String friendly = OnlineApi.friendlyStreamErr(ui.streamErr, true);
        return "在线音频流暂时加载失败（" + ui.shortTxt(friendly, 28) + "），可重试或换一门可播放课程。";
    }

    /** 换一门可播放课程：优先当前语料册筛选条件下的下一门可播课，无则回退全库可播课并直接开练第 1 节。 */
    public void switchToPlayable() {
        if (ui.corpus == null) return;
        final String fromId = ui.curVideo != null ? ui.curVideo.id : null;
        List<Model.Video> prefAll = Shelf.list(ui.corpus, ui.shelfSrc, ui.shelfLevel, ui.shelfDur, ui.shelfTopic, true);
        List<Model.Video> prefVis = new ArrayList<Model.Video>();
        for (Model.Video v : prefAll) if (ui.levelAllowsLevel(v.level)) prefVis.add(v);
        List<Model.Video> allPlay = Shelf.list(ui.corpus, Shelf.ALL, Shelf.ALL, Shelf.ALL, Shelf.ALL, true);
        Model.Video target = Shelf.nextPlayable(prefVis, fromId, allPlay);
        if (target == null) target = Shelf.nextPlayable(prefAll, fromId, allPlay);
        if (target == null) {
            ui.toast("当前在线服务暂无可播放音频的课程，请稍后再试");
            ui.host.invalidate();
            return;
        }
        ui.traceEvt("switch_playable\",\"from\":\"" + ui.esc(fromId == null ? "" : fromId) + "\",\"to\":\"" + ui.esc(target.id) + "\"");
        ui.openReal(target);
    }

    /** 手动重试当前课程音频（清掉旧失败状态并重新请求 /api/stream）。 */
    public void retryAudioStream() {
        if (ui.curVideo == null) return;
        final String vid = ui.curVideo.id;
        ui.toast("正在重新取流…");
        ui.startStreamOpen(vid, new Runnable() {
            @Override public void run() {
                if ("practice".equals(ui.cur) && ui.curVideo != null && vid.equals(ui.curVideo.id)) ui.startStep();
            }
        });
        ui.host.invalidate(); ui.traceState();
    }

    public void applyStartSection(Model.Video v, int idx, int sIdx, int step) {
        if (v == null || v.sections == null || idx < 0 || idx >= v.sections.length) return;
        ui.curVideo = v; ui.secIdx = idx; ui.ensureSec();
        ui.P.reset(ui.clamp(sIdx, 0, Math.max(0, ui.curSents.length - 1)), ui.clamp(step, 0, 6));
        ui.P.cc = Steps.CC[ui.P.step];
        ui.saveLast();
        ui.show("practice");
    }

    public void startAtSectionFromVideo(int idx) {
        if (ui.curVideo == null) return;
        final String vid = ui.curVideo.id;
        final int target = idx;
        ui.fetchVideoThen(vid, new Runnable() {
            @Override public void run() {
                Model.Video full = ui.corpus.byId(vid);
                if (full == null) return;
                ui.applyStartSection(full, target, 0, 0);
                ui.ensureSec();
                if (ui.curSec != null) ui.toast("小节 " + (ui.secIdx + 1) + " · " + ui.curSec.startLabel + "–" + ui.curSec.endLabel + " · " + ui.curSec.sentenceCount + " 句");
            }
        });
    }

    /**
     * 下一节：在同一视频内按「易 / 难交替」排课（Plan.nextSection，优先未完成且难度相反的小节）；
     * 本视频可练小节全部完成 / 只剩当前节时，切到语料册下一个视频的第 1 节。
     */
    public void startNextSection() {
        if (ui.corpus == null || ui.corpus.videos.isEmpty()) return;
        Model.Video v = ui.curVideo != null ? ui.curVideo : ui.corpus.videos.get(0);
        final int idx; final Model.Video tv; final boolean alternate;
        int nxt = -1;
        if (v.sections != null && v.sections.length > 1) {
            boolean[] dn = new boolean[v.sections.length];
            for (int d : ui.progress.doneList(v.id)) if (d >= 0 && d < dn.length) dn[d] = true;
            int nx = Plan.nextSection(v.sections, dn, ui.secIdx);
            if (nx >= 0 && nx != ui.secIdx) nxt = nx;
        } else if (v.sections != null && v.sections.length == 1 && !ui.progress.isDone(v.id, 0) && ui.secIdx == 0) {
            nxt = 0; // 单小节视频还没练完：继续这一节
        }
        if (nxt >= 0) {
            tv = v; idx = nxt;
            alternate = v.sections.length > 1;
        } else {
            int i = ui.corpus.indexOf(v.id);
            tv = ui.corpus.videos.get((i + 1) % ui.corpus.videos.size());
            idx = 0;
            alternate = false;
        }
        final String vid = tv.id;
        ui.fetchVideoThen(vid, new Runnable() {
            @Override public void run() {
                Model.Video full = ui.corpus.byId(vid);
                if (full == null) return;
                ui.curVideo = full; ui.secIdx = Math.min(idx, full.sections.length - 1); ui.ensureSec();
                ui.P.reset(0, 0);
                ui.saveLast();
                ui.show("practice");
                if (ui.curSec != null) {
                    String pre = alternate ? "下一节（易/难交替）· " : (tv.id.equals(v.id) ? "下一节 · " : "下一视频 · ");
                    ui.toast(pre + "小节 " + (ui.secIdx + 1) + " · " + ui.curSec.startLabel + "–" + ui.curSec.endLabel + " · " + ui.curSec.difficulty + " · " + ui.curSec.sentenceCount + " 句");
                }
            }
        });
    }
}
