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

/** PlaybackController —— 音频流打开与播放、七步/快练步骤机、泛听播放、录音与跟读评分对比。
 * 从原 Ui 上帝类拆出的独立协作类，通过包级门面引用（ui）读写共享会话状态。
 */
final class PlaybackController {
    private final Ui ui;

    PlaybackController(Ui ui) { this.ui = ui; }

    void stopAudioInternal() {
        ui.epoch++; ui.gen++; ui.streamReq++;
        ui.pendingReady = null;
        if (ui.player.isPrepared()) ui.player.pause();
        ui.P.playing = false;
        ui.P.paused = false;
        ui.P.elapsedMs = 0;
    }

    /** 确保当前视频的在线流已准备好；未准备则发起「解析直链 → prepareAsync」，就绪后执行 onReady。 */
    public void ensureStreamForCurrent(Runnable onReady) {
        if (ui.curVideo == null) return;
        final String vid = ui.curVideo.id;
        if (ui.streamReady && vid.equals(ui.streamVid) && ui.player.isPrepared()) { if (onReady != null) onReady.run(); return; }
        if (ui.streamPreparing && vid.equals(ui.streamVid)) { if (onReady != null) { ui.pendingReady = onReady; ui.pendingReadyVid = vid; } return; }
        ui.startStreamOpen(vid, onReady);
    }

    void startStreamOpen(final String vid, Runnable onReady) {
        ui.streamVid = vid; ui.streamReady = false; ui.streamFailed = false; ui.streamPreparing = true; ui.streamErr = "";
        ui.streamAudioUnavailable = false;
        ui.streamOpenAt = ui.now(); ui.pendingReady = onReady; ui.pendingReadyVid = onReady == null ? null : vid;
        final int myReq = ++ui.streamReq;
        ui.traceEvt("stream_request\",\"vid\":\"" + ui.esc(vid) + "\"");
        ui.host.invalidate();
        ui.api.fetchStream(vid, new OnlineApi.Cb<OnlineApi.StreamInfo>() {
            @Override public void ok(OnlineApi.StreamInfo info) {
                if (myReq != ui.streamReq || !vid.equals(ui.streamVid)) return;
                ui.audioResolveMs = info.resolveMs;
                ui.streamReopenCount++;
                ui.player.open(info.url, new StreamPlayer.Listener() {
                    @Override public void onPrepared(int token, int prepareMs) {
                        if (myReq != ui.streamReq || !vid.equals(ui.streamVid)) return;
                        ui.streamPreparing = false; ui.streamReady = true; ui.streamFailed = false; ui.audioPrepareMs = prepareMs;
                        ui.traceEvt("stream_ready\",\"resolveMs\":" + ui.audioResolveMs + ",\"prepareMs\":" + prepareMs);
                        ui.host.invalidate(); ui.traceState();
                        Runnable r = ui.pendingReady; ui.pendingReady = null;
                        if (r != null && vid.equals(ui.streamVid)) r.run();
                    }
                    @Override public void onCompletion(int token) {
                        if (myReq != ui.streamReq) return;
                        ui.onPlayerCompleted();
                    }
                    @Override public void onError(int token, String msg) {
                        ui.handleStreamError(myReq, vid, msg, false);
                    }
                });
            }
            @Override public void fail(String err) {
                ui.handleStreamError(myReq, vid, err, true);
            }
        });
    }

    /** 取流失败 / 播放器错误的统一收尾（原先 onError 与 fail 各写一份，字段与 toast 文案不一致）。 */
    void handleStreamError(int myReq, String vid, String err, boolean fromFetch) {
        if (myReq != ui.streamReq) return;
        ui.streamPreparing = false; ui.streamReady = false; ui.streamFailed = true; ui.streamErr = err;
        Model.Video cv = ui.corpus != null ? ui.corpus.byId(vid) : ui.curVideo;
        ui.streamAudioUnavailable = (fromFetch && OnlineApi.isAudioUnavailable(err)) || (cv != null && !cv.audioPlayable);
        ui.streamErrorCount++; ui.lastNetErr = "stream: " + err;
        ui.P.playing = false; ui.P.paused = false;
        if ("listen".equals(ui.cur)) { ui.listenOn = false; ui.listenPaused = false; ui.listenFocusPause(); }
        ui.toast(ui.streamAudioUnavailable ? "本课程暂无音频源 · 可换一门可播放课程" : (fromFetch ? "在线取流失败 · 点「重试」或换一门课" : "音频播放中断 · 点「重试」恢复"));
        ui.host.invalidate(); ui.traceState();
    }

    void onPlayerCompleted() {
        if ("practice".equals(ui.cur) && ui.P.playing && !ui.P.paused && !ui.P.recording) {
            Model.Sentence s = ui.curSentence();
            if (s != null && ui.P.elapsedMs < s.durMs) { ui.P.elapsedMs = s.durMs + 1; }
            if (ui.shadowPending) { ui.shadowPending = false; ui.onShadowListenDone(); }
            else if (ui.replayOnce) { ui.replayOnce = false; ui.P.playing = false; ui.P.paused = false; ui.P.elapsedMs = 0; ui.host.invalidate(); ui.traceState(); }
            else ui.onLapComplete();
        }
    }

    /** 进入某个步骤：自动步开播；确认步只渲染并提示。 */
    public void startStep() {
        if (!"practice".equals(ui.cur)) return;
        ui.shadowPending = false;
        ui.replayOnce = false;
        ui.ensureSec();
        if (ui.curSents.length == 0) {
            if (ui.curVideo != null) {
                ui.fetchVideoThen(ui.curVideo.id, new Runnable() {
                    @Override public void run() { ui.ensureSec(); if ("practice".equals(ui.cur)) ui.show("practice"); }
                });
            } else ui.show("home");
            return;
        }
        final int myEpoch = ++ui.epoch;
        ui.gen++;
        ui.P.cc = Steps.CC[ui.P.step];
        ui.P.recording = false;
        ui.host.invalidate();
        ui.traceState();
        if (Steps.USER[ui.P.step]) {
            ui.P.playing = false; ui.P.paused = false;
            ui.toast(ui.P.step == 6 ? "按 OK 或点「跟读评分」开始录音" : "按 OK 进入「" + Steps.name(ui.P.step, ui.loopCfg) + "」");
            ui.host.invalidate();
            ui.ensureStreamForCurrent(null);
            return;
        }
        ui.ensureStreamForCurrent(new Runnable() {
            @Override public void run() {
                if (myEpoch != ui.epoch || !"practice".equals(ui.cur)) return;
                if (Steps.USER[ui.P.step]) return;
                ui.startSentenceAudio();
            }
        });
    }

    /** 从当前句句首开始播一遍（在线流 seek 到 startMs - 留白）。 */
    void startSentenceAudio() {
        Model.Sentence s = ui.curSentence();
        if (s == null || !ui.streamReady || !ui.player.isPrepared()) return;
        int lead = Math.min(ui.LEAD_MS, Math.max(0, s.startMs));
        int pos = Math.max(0, s.startMs - lead);
        ui.player.startAt(pos, ui.P.speed);
        long t = ui.now();
        ui.anchorUptime = t + (long) (lead / Math.max(0.1f, ui.P.speed));
        ui.P.playing = true; ui.P.paused = false; ui.P.recording = false; ui.P.elapsedMs = 0;
        if (ui.firstAudioMs < 0 && ui.streamOpenAt > 0) ui.firstAudioMs = (int) (ui.now() - ui.streamOpenAt);
        ui.traceEvt("audio_start\",\"step\":" + ui.P.step + ",\"s\":" + ui.P.s + ",\"speed\":" + ui.P.speed + ",\"resolveMs\":" + ui.audioResolveMs + ",\"prepareMs\":" + ui.audioPrepareMs);
        ui.host.invalidate(); ui.traceState();
    }

    /** 当前步骤名称：七步法带遍数；快练 3 步为「盲听 / 同步朗读 / 录音对比」。 */
    public String stepLabel(int step) {
        return ui.P.quick ? Steps.quickName(step) : Steps.name(step, ui.loopCfg);
    }

    void onLapComplete() {
        Model.Sentence s = ui.curSentence();
        if (s == null) return;
        int wasStep = ui.P.step;
        int lapIdx = ui.P.repeat;
        boolean wasQuick = ui.P.quick;
        int need = ui.P.needLoops(ui.loopCfg);
        ui.P.playing = false; ui.P.paused = false;
        ui.player.pause();
        int act = ui.P.onLapComplete(ui.loopCfg);
        final int myEpoch = ui.epoch;
        final int myGen = ++ui.gen;
        ui.traceEvt("lap\",\"step\":" + wasStep + ",\"repeat\":" + lapIdx + ",\"act\":" + act + ",\"quick\":" + wasQuick);
        if (act == PracticeState.ACT_RELOOP) {
            ui.toast(ui.stepLabel(wasStep) + " · 第 " + ui.P.repeat + " / " + need + " 遍");
            ui.host.invalidate(); ui.traceState();
            ui.schedule(myGen, myEpoch, 420, new Runnable() {
                @Override public void run() {
                    if (!"practice".equals(ui.cur) || ui.P.step != wasStep || ui.P.recording) return;
                    if (ui.streamReady) ui.startSentenceAudio(); else ui.startStep();
                }
            });
        } else if (act == PracticeState.ACT_NEXT_STEP) {
            ui.saveLast();
            ui.host.invalidate(); ui.traceState();
            ui.schedule(myGen, myEpoch, 850, new Runnable() {
                @Override public void run() {
                    if (!"practice".equals(ui.cur)) return;
                    if (Steps.USER[ui.P.step]) {
                        ui.P.playing = false; ui.P.paused = false; ui.P.cc = Steps.CC[ui.P.step];
                        ui.toast(ui.P.step == 6 ? "按 OK 或点「跟读评分」开始录音" : "按 OK 进入「" + ui.stepLabel(ui.P.step) + "」");
                        ui.host.invalidate(); ui.traceState();
                        ui.ensureStreamForCurrent(null);
                    } else ui.startStep();
                }
            });
        } else {
            ui.saveLast();
            ui.toast((wasQuick ? "快练完成" : "七步完成") + " · 看本节小结");
            ui.host.invalidate(); ui.traceState();
            ui.schedule(myGen, myEpoch, 900, new Runnable() {
                @Override public void run() { if ("practice".equals(ui.cur)) ui.show("summary"); }
            });
        }
    }

    /** 延迟任务：页面切换 / epoch 变化 / 手动 gen++ 后自动失效。 */
    void schedule(final int myGen, final int myEpoch, long delayMs, final Runnable r) {
        ui.host.postDelayed(new Runnable() {
            @Override public void run() {
                if (myGen != ui.gen || myEpoch != ui.epoch) return;
                r.run();
            }
        }, delayMs);
    }

    /** 帧回调：驱动播放进度 / 录音超时 / AI 揭示 / toast 过期。返回是否需要重绘。 */
    public boolean onFrame() {
        long t = ui.now();
        boolean need = false;
        if (ui.aiOpen && !ui.aiRevealed && t >= ui.aiRevealAt) { ui.aiRevealed = true; need = true; }
        else if (ui.aiOpen && !ui.aiRevealed) need = true;
        if (ui.toastMsg != null && t >= ui.toastUntil) { ui.toastMsg = null; ui.toastUntil = 0; need = true; }
        if (ui.oneShotUntil > 0 && t >= ui.oneShotUntil) {
            ui.oneShotUntil = 0; if (ui.player.isPrepared()) ui.player.pause(); need = true;
        }
        if (ui.recPlayerUntil > 0 && t >= ui.recPlayerUntil) { ui.stopRecPlayer(); need = true; }
        if (ui.P.recording && ui.recorder.isRunning() && ui.recorder.reachedMax()) { ui.finishRecording(); need = true; }
        if ((ui.loading && !ui.loadFailed) || ui.busyMsg != null || ui.streamPreparing || (ui.P.recording && ui.recorder.isRunning())
                || (ui.voiceOpen && ui.voiceListening) || (ui.aiOpen && ui.llmBusy) || ui.llmBusy) {
            if (t - ui.lastAnimTick >= 110) { ui.lastAnimTick = t; need = true; }
        }
        if ("listen".equals(ui.cur) && ui.listenOn && !ui.listenPaused && ui.streamReady && ui.curSents.length > 0) {
            Model.Sentence ls = ui.curSents[ui.clamp(ui.listenS, 0, ui.curSents.length - 1)];
            if (t - ui.anchorUptime >= ls.durMs + ui.TAIL_MS) {
                ui.listenAdvance();
            } else need = true;
        }
        if ("practice".equals(ui.cur) && ui.P.playing && !ui.P.paused && !ui.P.recording && ui.streamReady) {
            Model.Sentence s = ui.curSentence();
            if (s != null) {
                double elapsed = (t - ui.anchorUptime) * (double) ui.P.speed;
                ui.P.elapsedMs = elapsed;
                if (elapsed >= s.durMs + ui.TAIL_MS) {
                    if (ui.shadowPending) { ui.shadowPending = false; ui.onShadowListenDone(); }
                    else if (ui.replayOnce) { ui.replayOnce = false; ui.P.playing = false; ui.P.paused = false; ui.player.pause(); ui.host.invalidate(); ui.traceState(); }
                    else ui.onLapComplete();
                } else need = true;
            }
        }
        return need;
    }

    public void togglePlay() {
        if (!"practice".equals(ui.cur)) return;
        if (ui.P.recording) { ui.finishRecording(); return; }   // 录音 / 跟读中：主按钮 OK 也直接结束并评分（与状态栏「OK 结束并评分」一致）
        ui.shadowPending = false;
        ui.replayOnce = false;
        Model.Sentence s = ui.curSentence();
        if (s == null) return;
        if (ui.P.playing && !ui.P.paused) {
            ui.P.elapsedMs = (ui.now() - ui.anchorUptime) * (double) ui.P.speed;
            ui.P.playing = false; ui.P.paused = true; ui.player.pause();
            ui.host.invalidate(); ui.traceState();
            ui.toast("已暂停 · 再按播放继续");
            return;
        }
        if (!ui.streamReady) {
            ui.ensureStreamForCurrent(new Runnable() {
                @Override public void run() {
                    if (!"practice".equals(ui.cur)) return;
                    if (ui.P.playing && !ui.P.paused) return;
                    ui.togglePlay();
                }
            });
            ui.toast(ui.streamPreparing ? "正在在线取流…" : "正在重试取流…");
            ui.host.invalidate();
            return;
        }
        double elapsed = ui.P.paused ? ui.P.elapsedMs : 0;
        if (elapsed <= 0 || elapsed >= s.durMs - 30) {
            ui.startSentenceAudio();
            ui.toast("播放");
        } else {
            ui.player.start();
            if (ui.P.speed != 1f) ui.player.setSpeed(ui.P.speed);
            ui.anchorUptime = ui.now() - (long) (elapsed / Math.max(0.1f, ui.P.speed));
            ui.P.playing = true; ui.P.paused = false;
            ui.host.invalidate(); ui.traceState();
            ui.toast("播放");
        }
    }

    public void handlePrimary() {
        if (!"practice".equals(ui.cur)) return;
        if (ui.streamFailed) { ui.retryAudioStream(); return; } // 取流失败时主按钮即「重试音频」，OK 一键恢复
        if (ui.streamFailed) { ui.retryAudioStream(); return; } // 取流失败时主按钮即「重试音频」，OK 一键恢复
        if (Steps.USER[ui.P.step]) {
            if (ui.P.step == 6) ui.toggleRec();
            else { ui.initHardChecked(); ui.show("hard"); }
            return;
        }
        ui.togglePlay();
    }

    public void replay() {
        if (!"practice".equals(ui.cur)) return;
        if (ui.P.recording) { ui.toast("录音中 · 先按 OK 结束录音"); return; }
        ui.shadowPending = false;
        ui.ensureStreamForCurrent(new Runnable() {
            @Override public void run() {
                if (!"practice".equals(ui.cur) || ui.P.recording) return;
                ui.epoch++; ui.gen++;
                ui.replayOnce = Steps.USER[ui.P.step];
                ui.startSentenceAudio();
                ui.toast("重听当前句");
            }
        });
        if (!ui.streamReady) ui.toast("正在在线取流…");
    }

    public void nextSent() {
        if (ui.curSents.length == 0) return;
        if (ui.P.recording) { ui.toast("录音中 · 先结束录音"); return; }
        ui.gen++; ui.epoch++;
        ui.shadowPending = false; ui.replayOnce = false;
        ui.wordMode = false;
        ui.P.nextSentence(ui.curSents.length);
        ui.saveLast();
        ui.toast("句子 " + (ui.P.s + 1) + " / " + ui.curSents.length + " · 保持第 " + (ui.P.step + 1) + " 步");
        ui.host.invalidate(); ui.traceState();
        ui.startStep();
    }

    public void prevSent() {
        if (ui.curSents.length == 0) return;
        if (ui.P.recording) { ui.toast("录音中 · 先结束录音"); return; }
        ui.gen++; ui.epoch++;
        ui.shadowPending = false; ui.replayOnce = false;
        ui.wordMode = false;
        ui.P.prevSentence(ui.curSents.length);
        ui.saveLast();
        ui.toast("句子 " + (ui.P.s + 1) + " / " + ui.curSents.length + " · 保持第 " + (ui.P.step + 1) + " 步");
        ui.host.invalidate(); ui.traceState();
        ui.startStep();
    }

    public void setCC(boolean on) {
        if (ui.P.cc == on) { ui.toast(on ? "字幕 已开" : "字幕 已关"); return; }
        ui.P.cc = on;
        ui.host.invalidate(); ui.traceState();
        ui.toast(on ? "字幕 英（中文字幕轨不存在）" : "字幕 关 · 只听节奏与语调");
    }

    public void toggleCC() {
        ui.P.cc = !ui.P.cc;
        ui.host.invalidate(); ui.traceState();
        ui.toast(ui.P.cc ? "字幕 英（中文字幕轨不存在）" : "字幕 关 · 只听节奏与语调");
    }

    public void setSpeed(float ns) {
        if (Math.abs(ns - ui.P.speed) < 0.01f) { ui.toast("语速 " + String.format(java.util.Locale.US, "%.1f", ns) + "x"); return; }
        if (ui.P.playing && !ui.P.paused) {
            double el = ui.P.elapsedMs;
            ui.P.speed = ns;
            ui.anchorUptime = ui.now() - (long) (el / Math.max(0.1f, ns));
            if (ui.streamReady) ui.player.setSpeed(ns);
        } else ui.P.speed = ns;
        ui.host.invalidate(); ui.traceState();
        ui.toast("语速 " + String.format(java.util.Locale.US, "%.1f", ns) + "x" + (ns < 0.99f ? " · 慢速精听，熟悉后回到 1.0x" : " · 原速"));
    }

    public void toggleSpeed() {
        ui.setSpeed(ui.P.speed == 1f ? 0.8f : 1f);
    }

    /** 开始/继续计一段泛听专注时间（仅在真正播放时调用）。 */
    void listenFocusResume() {
        if (ui.listenFocusFrom <= 0) ui.listenFocusFrom = ui.now();
    }

    /** 暂停/出错/切后台：结束当前计时段（暂停期间不计专注）。 */
    void listenFocusPause() {
        if (ui.listenFocusFrom > 0) {
            ui.listenFocusAccumMs += Math.max(0, ui.now() - ui.listenFocusFrom);
            ui.listenFocusFrom = 0;
        }
    }

    /** 离开泛听页 / 销毁 / 泛听完结：把未满 1 秒的零头也结算并累加到今日专注；不足 1 秒不记。 */
    void flushListenFocus() {
        ui.listenFocusPause();
        int secs = (int) (ui.listenFocusAccumMs / 1000);
        ui.listenFocusAccumMs -= secs * 1000L;
        if (secs > 0) { ui.progress.addFocus(ui.today(), secs); ui.saveProgress(); }
    }

    /** 打开泛听模式：确保当前视频全文已在线获取，再进入「泛听」页自动连续播放。 */
    public void openListen() {
        if (ui.corpus == null) return;
        if (ui.curVideo == null) {
            if (ui.corpus.videos.isEmpty()) return;
            ui.curVideo = ui.corpus.videos.get(0); ui.secIdx = 0; ui.ensureSec();
        }
        final String vid = ui.curVideo.id;
        ui.fetchVideoThen(vid, new Runnable() {
            @Override public void run() {
                ui.ensureSec();
                if ("listen".equals(ui.cur)) { ui.toggleListen(); return; }
                ui.show("listen");
            }
        });
    }

    /** 泛听播放 / 暂停 / 继续。进入泛听页会自动调用一次开始播放。 */
    public void toggleListen() {
        if (!"listen".equals(ui.cur)) return;
        if (ui.listenOn && !ui.listenPaused) {
            ui.listenElapsedMs = Math.max(0, ui.now() - ui.anchorUptime);
            ui.listenPaused = true;
            ui.listenFocusPause();
            if (ui.player.isPrepared()) ui.player.pause();
            ui.toast("泛听已暂停 · OK 继续");
            ui.host.invalidate(); ui.traceState();
            return;
        }
        if (!ui.streamReady) {
            ui.ensureStreamForCurrent(new Runnable() {
                @Override public void run() {
                    if (!"listen".equals(ui.cur)) return;
                    if (ui.listenOn && ui.listenPaused) {
                        ui.player.start();
                        ui.anchorUptime = ui.now() - (long) ui.listenElapsedMs;
                        ui.listenPaused = false;
                        ui.listenFocusResume();
                        ui.toast("继续泛听");
                        ui.host.invalidate(); ui.traceState();
                    } else ui.startListenSentence();
                }
            });
            ui.toast(ui.streamPreparing ? "正在在线取流…" : "正在重试取流…");
            ui.host.invalidate(); ui.traceState();
            return;
        }
        if (ui.listenOn && ui.listenPaused) {
            ui.player.start();
            ui.anchorUptime = ui.now() - (long) ui.listenElapsedMs;
            ui.listenPaused = false;
            ui.listenFocusResume();
            ui.toast("继续泛听");
            ui.host.invalidate(); ui.traceState();
        } else ui.startListenSentence();
    }

    void startListenSentence() {
        if (!"listen".equals(ui.cur) || ui.curSents.length == 0 || !ui.streamReady || !ui.player.isPrepared()) {
            ui.listenOn = false; ui.listenPaused = false;
            ui.host.invalidate(); ui.traceState();
            return;
        }
        ui.listenS = ui.clamp(ui.listenS, 0, ui.curSents.length - 1);
        Model.Sentence s = ui.curSents[ui.listenS];
        int lead = Math.min(ui.LEAD_MS, Math.max(0, s.startMs));
        ui.player.startAt(Math.max(0, s.startMs - lead), 1f);
        ui.anchorUptime = ui.now() + (long) lead;
        ui.listenOn = true; ui.listenPaused = false; ui.listenElapsedMs = 0;
        ui.listenFocusResume();
        ui.traceEvt("listen_play\",\"vid\":\"" + ui.esc(ui.curVideo == null ? "" : ui.curVideo.id) + "\",\"sec\":" + ui.secIdx + ",\"s\":" + ui.listenS + ",\"durMs\":" + s.durMs);
        ui.host.invalidate(); ui.traceState();
    }

    void listenAdvance() {
        if (ui.curSents.length > 0 && ui.listenS + 1 < ui.curSents.length) {
            ui.listenS++;
            ui.startListenSentence();
            return;
        }
        if (ui.curVideo != null && ui.curVideo.sections != null && ui.secIdx + 1 < ui.curVideo.sections.length) {
            ui.secIdx++; ui.ensureSec(); ui.listenS = 0;
            ui.toast("泛听继续 · 小节 " + (ui.secIdx + 1) + " / " + ui.curVideo.sections.length);
            ui.startListenSentence();
            return;
        }
        ui.listenOn = false; ui.listenPaused = false;
        if (ui.player.isPrepared()) ui.player.pause();
        ui.flushListenFocus();
        ui.saveProgress();
        ui.traceEvt("listen_done\",\"sec\":" + ui.secIdx + ",\"todayMin\":" + ui.progress.todayMinutes(ui.todayDays()));
        ui.toast("泛听完成 · 今日专注 " + ui.progress.todayMinutes(ui.todayDays()) + " 分钟（目标 10 分钟）");
        ui.host.invalidate(); ui.traceState();
    }

    /** 泛听页手动切到下一节（同一视频内；最后一节则提示结束）。 */
    public void listenNextSec() {
        if (!"listen".equals(ui.cur) || ui.curVideo == null) return;
        if (ui.curVideo.sections == null || ui.secIdx + 1 >= ui.curVideo.sections.length) { ui.toast("已是本视频最后一节 · 可回语料册换一个视频"); return; }
        ui.secIdx++; ui.ensureSec(); ui.listenS = 0;
        ui.toast("泛听 · 小节 " + (ui.secIdx + 1) + " / " + ui.curVideo.sections.length);
        if (ui.listenOn && !ui.listenPaused) ui.startListenSentence();
        else { ui.host.invalidate(); ui.traceState(); }
    }

    public void listenOriginal() {
        Model.Sentence s = ui.curSentence();
        if (s == null || ui.curSents.length == 0) { ui.toast("当前没有可重听的句子"); return; }
        ui.ensureStreamForCurrent(new Runnable() {
            @Override public void run() {
                Model.Sentence s2 = ui.curSentence();
                if (s2 == null || !ui.streamReady) return;
                int lead = Math.min(ui.LEAD_MS, Math.max(0, s2.startMs));
                ui.player.startAt(Math.max(0, s2.startMs - lead), ui.P.speed);
                ui.oneShotUntil = ui.now() + (long) ((lead + s2.durMs + ui.TAIL_MS) / Math.max(0.1f, ui.P.speed));
                ui.host.invalidate(); ui.traceState();
            }
        });
        ui.toast(ui.streamReady ? "重听原句（在线流）" : "正在在线取流…");
    }

    public void playRecording() {
        if (ui.lastRec == null || !ui.lastRec.ok || ui.lastRec.path.isEmpty()) { ui.toast("还没有可播放的录音"); return; }
        ui.stopRecPlayer();
        try {
            final MediaPlayer mp = new MediaPlayer();
            ui.recPlayer = mp;
            mp.setDataSource(ui.lastRec.path);
            mp.setOnCompletionListener(new MediaPlayer.OnCompletionListener() {
                @Override public void onCompletion(MediaPlayer m) { ui.stopRecPlayer(); ui.host.invalidate(); }
            });
            mp.setOnErrorListener(new MediaPlayer.OnErrorListener() {
                @Override public boolean onError(MediaPlayer m, int what, int extra) { ui.stopRecPlayer(); ui.toast("录音播放失败"); return true; }
            });
            mp.prepare();
            mp.start();
            ui.recPlayerUntil = ui.now() + ui.lastRec.durMs + 1500;
            ui.toast("播放我的录音");
            ui.host.invalidate(); ui.traceState();
        } catch (Exception e) {
            ui.stopRecPlayer();
            ui.toast("录音播放失败：" + e.getMessage());
        }
    }

    public void stopRecPlayer() {
        ui.recPlayerUntil = 0;
        if (ui.recPlayer != null) {
            try { ui.recPlayer.stop(); } catch (Exception ignored) { }
            try { ui.recPlayer.release(); } catch (Exception ignored) { }
            ui.recPlayer = null;
        }
    }

    public void rerecord() {
        ui.P.repeat = 0; ui.P.elapsedMs = 0;
        ui.saveLast();
        ui.show("practice");
        ui.host.postDelayed(new Runnable() {
            @Override public void run() {
                if ("practice".equals(ui.cur) && !ui.P.recording) ui.startShadow();
            }
        }, 480);
    }

    public void compareDone() {
        if (ui.P.step == 6) ui.show("summary"); else ui.show("practice");
    }

    /**
     * 跟读（引导式）：先播一遍当前句原声，播完自动开始录音跟读；再按一次结束并评分。
     * 不改变当前所在步骤（第 7 步录音走 record 流程会切到第 7 步）。
     */
    public void startShadow() {
        if (!"practice".equals(ui.cur)) return;
        if (ui.curSents.length == 0) return;
        if (ui.P.recording) { ui.finishRecording(); return; }
        if (ui.menuOpen || ui.loopOpen || ui.aiOpen || ui.wordOpen || ui.voiceOpen) ui.closeAllModals();
        if (!ui.host.hasRecordPermission()) {
            ui.shadowAfterPerm = true; ui.recPermissionPending = true;
            ui.host.requestRecordPermission();
            ui.toast("需要麦克风权限：请在弹窗中选择允许后自动开始跟读");
            return;
        }
        ui.shadowPending = true;
        ui.traceEvt("shadow_start\",\"step\":" + ui.P.step + ",\"s\":" + ui.P.s + ",\"playing\":" + ui.P.playing);
        if (ui.P.playing && !ui.P.paused) {
            // 正在播原声：这一遍播完立刻开始跟读录音
            ui.toast("听完这句原声，自动开始跟读录音…");
            ui.host.invalidate(); ui.traceState();
            return;
        }
        ui.ensureStreamForCurrent(new Runnable() {
            @Override public void run() {
                if (!"practice".equals(ui.cur) || !ui.shadowPending || ui.P.recording) return;
                ui.epoch++; ui.gen++;
                ui.replayOnce = false;
                ui.startSentenceAudio();
                ui.toast("● 先听原声 · 播完自动开始跟读录音，读完按 OK 评分");
                ui.host.invalidate(); ui.traceState();
            }
        });
        if (!ui.streamReady) ui.toast(ui.streamPreparing ? "正在在线取流… 取到后先听原声再跟读" : "正在在线取流…");
        ui.host.invalidate(); ui.traceState();
    }

    /** 原声播完 → 自动进入跟读录音（shadow 流程不改变步骤）。 */
    void onShadowListenDone() {
        ui.P.playing = false; ui.P.paused = false;
        if (ui.player.isPrepared()) ui.player.pause();
        if (!"practice".equals(ui.cur)) return;
        if (ui.beginRec("shadow")) {
            ui.toast("● 跟读中 · 跟着节奏读完，按 OK 结束并评分");
            ui.host.invalidate(); ui.traceState();
        }
    }

    /** 开始录音；purpose = "shadow"（跟读，保持当前步骤）或 "record"（第 7 步录音 / 录音键，切到第 7 步）。 */
    boolean beginRec(String purpose) {
        if (ui.curSents.length == 0) return false;
        ui.recPurpose = purpose;
        if (!ui.host.hasRecordPermission()) {
            ui.recPermissionPending = true;
            if ("shadow".equals(purpose)) ui.shadowAfterPerm = true; else ui.recordAfterPerm = true;
            ui.host.requestRecordPermission();
            ui.toast("需要麦克风权限：请在弹窗中选择允许");
            return false;
        }
        boolean ok = ui.recorder.start(ui.host.ctx());
        if (!ok) {
            ui.micErr = "AudioRecord 初始化失败（设备无麦克风或被占用）";
            ui.toast("麦克风不可用：" + ui.micErr);
            ui.host.invalidate(); ui.traceState();
            return false;
        }
        ui.gen++; ui.epoch++;
        ui.shadowPending = false; ui.replayOnce = false;
        if (ui.player.isPrepared()) ui.player.pause();
        if ("record".equals(purpose)) {
            ui.P.beginRecording();
            ui.P.cc = Steps.CC[6];
        } else {
            ui.P.playing = false; ui.P.paused = false; ui.P.elapsedMs = 0;
            ui.P.recording = true;
        }
        ui.saveLast();
        ui.micErr = "";
        ui.traceEvt("rec_start\",\"purpose\":\"" + purpose + "\",\"step\":" + ui.P.step + ",\"s\":" + ui.P.s);
        ui.host.invalidate(); ui.traceState();
        return true;
    }

    public void toggleRec() {
        if (!"practice".equals(ui.cur)) return;
        if (ui.curSents.length == 0) return;
        if (!ui.P.recording) {
            if (ui.beginRec("record")) ui.toast("● 录音中 · 边理解边跟读 · 再按 OK 结束并评分");
        } else ui.finishRecording();
    }

    public boolean finishRecording() {
        if (!ui.P.recording) return false;
        Recorder.Result r = ui.recorder.stop(ui.host.ctx());
        ui.P.endRecording();
        ui.micSource = ui.recorder.sourceName();
        if (r.ok) {
            ui.lastRec = r; ui.recCount++; ui.audioRecMs = r.durMs; ui.micErr = "";
            Model.Sentence s = ui.curSentence();
            ShadowScore.Result sr = ShadowScore.score(s, r.durMs, r.onsetMs, r.avgDb, r.peakDb, r.pauseRatio, r.env);
            ui.lastScore = sr;
            boolean baseRec = false;
            if (sr.valid && sr.recWpm > 0 && ui.curVideo != null) {
                baseRec = ui.progress.recordBaseline(ui.todayDays(), sr.recWpm, sr.pauseCount, ui.curVideo.id);
                if (baseRec) ui.saveProgress();
            }
            ui.traceEvt("rec_done\",\"durMs\":" + r.durMs + ",\"avgDb\":" + Math.round(r.avgDb) + ",\"onsetMs\":" + r.onsetMs
                    + ",\"pauseRatio\":" + String.format(java.util.Locale.US, "%.2f", r.pauseRatio) + ",\"src\":\"" + ui.recorder.sourceName() + "\"");
            ui.traceEvt("score\",\"valid\":" + sr.valid + ",\"total\":" + sr.total + ",\"grade\":\"" + sr.grade
                    + "\",\"rhythm\":" + sr.rhythm + ",\"complete\":" + sr.complete + ",\"fluency\":" + sr.fluency
                    + ",\"volume\":" + sr.volume + ",\"onset\":" + sr.onset + ",\"corr\":" + String.format(java.util.Locale.US, "%.2f", sr.corr)
                    + ",\"purpose\":\"" + ui.recPurpose + "\",\"refDurMs\":" + sr.refDurMs + ",\"recDurMs\":" + sr.recDurMs
                    + ",\"recWpm\":" + sr.recWpm + ",\"pauseCount\":" + sr.pauseCount + ",\"quick\":" + ui.P.quick
                    + ",\"baseline\":" + baseRec + ",\"baselines\":" + ui.progress.baselines().size());
            if (baseRec) ui.traceEvt("baseline\",\"wpm\":" + sr.recWpm + ",\"pauses\":" + sr.pauseCount + ",\"n\":" + ui.progress.baselines().size());
            ui.toast(sr.valid ? ("跟读评分 " + sr.total + " 分 · " + sr.grade + " · 查看分项与建议") : "未检测到清晰人声 · 评分无效（0 分）");
            ui.host.invalidate(); ui.traceState();
            final int myEpoch = ui.epoch;
            ui.schedule(ui.gen, myEpoch, 560, new Runnable() {
                @Override public void run() { if ("practice".equals(ui.cur)) ui.show("compare"); }
            });
            return true;
        } else {
            ui.lastRec = r; ui.micErr = r.error; ui.lastScore = null;
            ui.toast("录音失败：" + r.error);
            ui.host.invalidate(); ui.traceState();
            return false;
        }
    }

    public void onRecordPermission(boolean granted) {
        ui.recPermissionPending = false;
        boolean shadow = ui.shadowAfterPerm, record = ui.recordAfterPerm;
        ui.shadowAfterPerm = false; ui.recordAfterPerm = false;
        if (granted) {
            ui.toast("已获得麦克风权限");
            if ("practice".equals(ui.cur) && !ui.P.recording) {
                if (shadow) ui.startShadow(); else if (record) ui.toggleRec();
            }
        } else {
            ui.toast("未授予麦克风权限：跟读评分不可用，其它练习不受影响");
        }
        ui.host.invalidate(); ui.traceState();
    }
}
