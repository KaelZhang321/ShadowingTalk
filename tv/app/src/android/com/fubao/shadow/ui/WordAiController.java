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

/** WordAiController —— 选词查词、生词本操作、AI 解析（LLM/本地回退）、复读次数与「更多」菜单。
 * 从原 Ui 上帝类拆出的独立协作类，通过包级门面引用（ui）读写共享会话状态。
 */
final class WordAiController {
    private final Ui ui;

    WordAiController(Ui ui) { this.ui = ui; }

    public void saveLoopCfg() { ui.sp.edit().putString("loop", ui.loopCfg.toJson()).apply(); }

    public void saveVocab() { ui.sp.edit().putString("vocab", ui.vocab.toJson()).apply(); }

    void initHardChecked() {
        List<HardItem> items = ui.hardItems();
        ui.hardCount = items.size();
        int shown = Math.min(8, items.size());
        ui.hardChecked = new boolean[shown];
        for (int i = 0; i < shown && i < 3; i++) ui.hardChecked[i] = true;
    }

    public List<HardItem> hardItems() {
        List<HardItem> out = new ArrayList<HardItem>();
        java.util.HashSet<String> seen = new java.util.HashSet<String>();
        for (int si = 0; si < ui.curSents.length; si++) {
            Model.Sentence s = ui.curSents[si];
            if (s.changes == null) continue;
            for (Model.Change c : s.changes) {
                String k = c.type + "|" + c.from;
                if (seen.contains(k)) continue;
                seen.add(k);
                out.add(new HardItem(si, c.type, c.from, c.to, c.hint));
            }
        }
        return out;
    }

    void startLlm(final String kind, final int seq) {
        final String prompt = "sent".equals(kind) ? AiTemplates.sentPrompt(ui.aiSentence()) : AiTemplates.wordPrompt(ui.wordInfo, ui.wordCtx != null ? ui.wordCtx.s : null);
        if (prompt == null || prompt.isEmpty()) return;
        ui.llmBusy = true; ui.aiRevealed = true; ui.aiSource = "llm"; ui.aiError = "";
        ui.traceEvt("ai_req\",\"kind\":\"" + ui.esc(kind) + "\",\"seq\":" + seq + ",\"model\":\"" + ui.esc(ui.llmModel) + "\",\"promptChars\":" + prompt.length());
        ui.host.invalidate(); ui.traceState();
        ui.api.fetchAi(kind, prompt, new OnlineApi.Cb<OnlineApi.AiResp>() {
            @Override public void ok(OnlineApi.AiResp r) {
                if (seq != ui.aiReqSeq || !ui.aiOpen || !kind.equals(ui.aiKind)) return;
                ui.llmBusy = false;
                List<AiTemplates.Sec> secs = AiTemplates.splitLlm("word".equals(kind), r.text);
                if (secs.isEmpty()) {
                    ui.aiSource = "local"; ui.aiLlmSecs = null; ui.aiError = "LLM 返回空内容";
                    ui.traceEvt("ai_resp\",\"source\":\"local\",\"seq\":" + seq + ",\"err\":\"empty\"");
                    ui.toast("LLM 返回空内容，已回退本地模板");
                    ui.host.invalidate(); ui.traceState();
                    return;
                }
                ui.aiLlmSecs = secs;
                ui.aiSource = "llm";
                ui.aiModel = (r.model == null || r.model.isEmpty()) ? ui.llmModel : r.model;
                ui.aiError = "";
                ui.aiScroll = 0;
                ui.traceEvt("ai_resp\",\"source\":\"llm\",\"seq\":" + seq + ",\"model\":\"" + ui.esc(ui.aiModel) + "\",\"chars\":" + r.text.length() + ",\"secs\":" + secs.size() + ",\"ms\":" + r.ms);
                ui.host.invalidate(); ui.traceState();
            }
            @Override public void fail(String err) {
                if (seq != ui.aiReqSeq || !ui.aiOpen || !kind.equals(ui.aiKind)) return;
                ui.llmBusy = false;
                ui.aiSource = "local"; ui.aiLlmSecs = null;
                ui.aiError = err == null ? "LLM 调用失败" : err;
                if (ui.aiError.contains("llm_not_configured")) ui.llmConfigured = false;
                ui.aiRevealed = true; ui.aiRevealAt = ui.now();
                ui.traceEvt("ai_resp\",\"source\":\"local\",\"seq\":" + seq + ",\"err\":\"" + ui.esc(ui.shortTxt(ui.aiError, 90)) + "\"");
                ui.toast("LLM 不可用，已回退本地模板：" + ui.shortTxt(ui.aiError, 36));
                ui.host.invalidate(); ui.traceState();
            }
        });
    }

    /** 设置页「测试 LLM 连接」：先查健康状态，再用一句小提示词真实走一次 /api/ai。 */
    public void testLlm() {
        if (ui.llmBusy) return;
        ui.llmBusy = true; ui.llmTestMs = -1;
        ui.traceEvt("llm_test\",\"start\":1");
        ui.host.invalidate(); ui.traceState();
        ui.api.fetchHealth(new OnlineApi.Cb<OnlineApi.Health>() {
            @Override public void ok(OnlineApi.Health h) {
                ui.llmChecked = true; ui.llmCheckedAt = ui.now(); ui.llmVersion = h.version == null ? "" : h.version;
                ui.llmConfigured = h.llmConfigured;
                ui.llmModel = h.llmModel == null ? "" : h.llmModel;
                ui.llmHost = h.llmHost == null ? "" : h.llmHost;
                ui.llmNote = h.llmNote == null ? "" : h.llmNote;
                ui.llmErr = "";
                if (!ui.llmConfigured) {
                    ui.llmBusy = false; ui.llmTestMs = -1;
                    ui.traceEvt("llm_test\",\"ok\":false,\"err\":\"not_configured\"");
                    ui.toast("LLM 未配置：服务端设置 LLM_BASE_URL / LLM_API_KEY 后重启即可（客户端会自动回退本地模板）");
                    ui.host.invalidate(); ui.traceState();
                    return;
                }
                final long t0 = ui.now();
                ui.api.fetchAi("sent", "你是鹦鹉跟读 TV 的英语讲解助手。这是一次连接测试：请只回复「连接正常」四个字。", new OnlineApi.Cb<OnlineApi.AiResp>() {
                    @Override public void ok(OnlineApi.AiResp r) {
                        ui.llmBusy = false; ui.llmTestMs = ui.now() - t0;
                        ui.traceEvt("llm_test\",\"ok\":true,\"model\":\"" + ui.esc(r.model == null ? "" : r.model) + "\",\"ms\":" + r.ms + ",\"chars\":" + r.text.length());
                        ui.toast("LLM 连接正常 · 模型 " + ((r.model == null || r.model.isEmpty()) ? ui.llmModel : r.model) + " · " + r.ms + " ms · 返回 " + r.text.length() + " 字");
                        ui.host.invalidate(); ui.traceState();
                    }
                    @Override public void fail(String err) {
                        ui.llmBusy = false; ui.llmTestMs = ui.now() - t0;
                        if (err != null && err.contains("llm_not_configured")) ui.llmConfigured = false;
                        ui.traceEvt("llm_test\",\"ok\":false,\"err\":\"" + ui.esc(ui.shortTxt(err == null ? "" : err, 90)) + "\"");
                        ui.toast("LLM 测试失败：" + ui.shortTxt(err == null ? "" : err, 44));
                        ui.host.invalidate(); ui.traceState();
                    }
                });
            }
            @Override public void fail(String err) {
                ui.llmBusy = false; ui.llmChecked = true; ui.llmConfigured = false; ui.llmErr = err == null ? "" : err;
                ui.traceEvt("llm_test\",\"ok\":false,\"err\":\"" + ui.esc(ui.shortTxt(ui.llmErr, 90)) + "\"");
                ui.toast("健康检查失败：" + ui.shortTxt(ui.llmErr, 44));
                ui.host.invalidate(); ui.traceState();
            }
        });
    }

    public String aiTag() {
        if (ui.aiShowPrompt) return "提示词 · 可交给 LLM";
        if (ui.llmBusy && ui.aiOpen) return "LLM 解析中… · " + (ui.llmModel.isEmpty() ? "在线代理" : ui.llmModel);
        if ("llm".equals(ui.aiSource) && ui.aiLlmSecs != null && !ui.aiLlmSecs.isEmpty()) return AiTemplates.tagLlm(ui.aiModel);
        if (ui.aiError != null && !ui.aiError.isEmpty()) return "LLM 调用失败 · 本地模板输出";
        return AiTemplates.TAG_LOCAL;
    }

    public void enterWordMode() {
        if (!"practice".equals(ui.cur)) return;
        if (ui.P.recording) { ui.toast("录音中 · 先结束录音再选词"); return; }
        if (ui.curSents.length == 0) return;
        if (ui.wordMode) { ui.exitWordMode(); return; }
        ui.shadowPending = false;
        Model.Sentence s = ui.curSentence(); if (s == null) return;
        if (ui.P.playing && !ui.P.paused) {
            ui.P.elapsedMs = (ui.now() - ui.anchorUptime) * (double) ui.P.speed;
            ui.P.playing = false; ui.P.paused = true; ui.player.pause();
        }
        ui.wordMode = true;
        int st = 0;
        for (int i = 0; i < s.words.length; i++) {
            if (!WordResolver.isFuncKey(ui.deck, s.words[i].w)) { st = i; break; }
        }
        ui.wIdx = Math.min(st, s.words.length - 1);
        ui.host.invalidate(); ui.traceState();
        ui.toast("选词：←→ 移动 · OK 查词 · 返回退出");
    }

    public void exitWordMode() {
        if (!ui.wordMode) return;
        ui.wordMode = false;
        ui.foc = 1; // 退出选词统一回到主操作胶囊（primary）
        ui.host.invalidate(); ui.traceState();
        ui.toast("已退出选词");
    }

    public void moveWordCursor(int d) {
        Model.Sentence s = ui.curSentence(); if (s == null || s.words.length == 0) return;
        ui.wIdx = (ui.wIdx + d + s.words.length) % s.words.length;
        ui.host.invalidate(); ui.traceState();
    }

    public void openWordByIndex(int i) {
        Model.Sentence s = ui.curSentence();
        if (s == null || i < 0 || i >= s.words.length) return;
        QuoteFinder.Quote q = new QuoteFinder.Quote();
        q.s = s; q.v = ui.curVideo; q.secIdx = ui.secIdx; q.si = ui.P.s; q.wi = i; q.same = true;
        ui.openWordByText(s.words[i].w, q, "practice");
    }

    public void openWordByText(String raw, QuoteFinder.Quote ctx, String from) {
        WordResolver.WordInfo info = WordResolver.resolve(ui.deck, raw);
        if (info.raw.isEmpty()) return;
        if (ctx == null) ctx = QuoteFinder.find(ui.deck, ui.corpus, ui.curVideo, ui.secIdx, info.raw);
        ui.closeAllModals();
        ui.wordInfo = info; ui.wordCtx = ctx; ui.wordKey = info.key != null ? info.key : info.raw; ui.wordFrom = from;
        ui.wordOpen = true;
        ui.wordScroll = 0; ui.aiScroll = 0; ui.foc = 0;
        ui.host.invalidate(); ui.traceState();
    }

    public void closeWord() {
        ui.wordOpen = false; ui.wordScroll = 0; ui.foc = "practice".equals(ui.cur) ? 1 : 0;
        ui.host.invalidate(); ui.traceState();
    }

    public void toggleAddWord() {
        if (ui.wordInfo == null) return;
        if (ui.wordInfo.key == null) { ui.toast("内置词库未收录此词形，暂不能加入生词本"); return; }
        boolean added = ui.vocab.toggle(ui.wordKey, "今天");
        ui.saveVocab();
        ui.toast(added ? "已加入生词本 · 今天先过一遍（间隔 1 / 3 / 7 / 15 天）" : "已从生词本移出");
        ui.host.invalidate(); ui.traceState();
    }

    public void wordReplay() {
        if (ui.wordCtx == null || ui.wordCtx.s == null) return;
        final QuoteFinder.Quote q = ui.wordCtx;
        ui.closeAllModals(); ui.foc = 0;
        if (q.v == null) return;
        final boolean sameVideo = ui.curVideo != null && q.v.id.equals(ui.curVideo.id);
        boolean samePlace = sameVideo && q.secIdx == ui.secIdx && "practice".equals(ui.cur);
        if (samePlace) {
            ui.P.s = ui.clamp(q.si, 0, Math.max(0, ui.curSents.length - 1));
            ui.saveLast();
            ui.host.invalidate();
            ui.replay();
            ui.toast("回原句重听 · 第 " + (ui.P.s + 1) + " 句");
            return;
        }
        final int targetSec = q.secIdx, targetSi = q.si;
        ui.fetchVideoThen(q.v.id, new Runnable() {
            @Override public void run() {
                Model.Video v = ui.corpus.byId(q.v.id);
                if (v == null) return;
                ui.applyStartSection(v, targetSec, targetSi, ui.P.step);
                ui.toast("已跳到示例句 · 小节 " + (targetSec + 1) + " 第 " + (targetSi + 1) + " 句");
            }
        });
    }

    public void openAi(String kind) {
        if ("word".equals(kind) && ui.wordInfo == null) return;
        if ("sent".equals(kind) && ui.aiSentence() == null) return;
        ui.aiKind = kind; ui.aiShowPrompt = false; ui.aiOpen = true; ui.aiRevealed = false; ui.aiRevealAt = ui.now() + 460;
        ui.menuOpen = false; ui.loopOpen = false;
        ui.aiScroll = 0; ui.foc = 0;
        ui.aiLlmSecs = null; ui.aiError = ""; ui.aiSource = "local"; ui.aiModel = "";
        int seq = ++ui.aiReqSeq;
        if (ui.llmConfigured) ui.startLlm(kind, seq);
        ui.host.invalidate(); ui.traceState();
    }

    public void closeAi() {
        ui.aiOpen = false; ui.aiShowPrompt = false; ui.aiScroll = 0;
        ui.aiReqSeq++;
        ui.llmBusy = false;
        ui.foc = (!ui.wordOpen && "practice".equals(ui.cur)) ? 1 : 0;
        ui.host.invalidate(); ui.traceState();
    }

    public Model.Sentence aiSentence() {
        if (ui.wordOpen && ui.wordCtx != null && ui.wordCtx.s != null) return ui.wordCtx.s;
        return ui.curSentence();
    }

    public List<AiTemplates.Sec> aiSections() {
        if (ui.aiLlmSecs != null && !ui.aiLlmSecs.isEmpty()) return ui.aiLlmSecs;
        if ("sent".equals(ui.aiKind)) {
            Model.Sentence s = ui.aiSentence();
            int wpm = -1;
            if (s != null && ui.curSec != null && ui.curSents != null) {
                for (Model.Sentence x : ui.curSents) if (x == s) { wpm = ui.curSec.wpm; break; }
            }
            return AiTemplates.sentSections(ui.deck, s, wpm);
        }
        Model.Sentence cs = ui.wordCtx != null ? ui.wordCtx.s : null;
        int si = ui.wordCtx != null ? ui.wordCtx.si : 0;
        int wi = ui.wordCtx != null ? ui.wordCtx.wi : 0;
        return AiTemplates.wordSections(ui.deck, ui.wordInfo, cs, si, wi);
    }

    public String aiPrompt() {
        if ("sent".equals(ui.aiKind)) return AiTemplates.sentPrompt(ui.aiSentence());
        return AiTemplates.wordPrompt(ui.wordInfo, ui.wordCtx != null ? ui.wordCtx.s : null);
    }

    public void togglePrompt() {
        ui.aiShowPrompt = !ui.aiShowPrompt; ui.aiScroll = 0; ui.foc = 0;
        ui.host.invalidate(); ui.traceState();
    }

    public void openLoop() {
        if (ui.loopOpen) return;
        ui.closeAllModals();
        ui.loopOpen = true; ui.foc = 0;
        ui.host.invalidate(); ui.traceState();
    }

    public void closeLoop() {
        if (!ui.loopOpen) return;
        ui.loopOpen = false; ui.foc = "practice".equals(ui.cur) ? 1 : 0;
        ui.toast("复读次数：盲听 " + ui.loopCfg.get("listen") + " / 跟读 " + ui.loopCfg.get("mumble") + " / 同步 " + ui.loopCfg.get("sync")
                + " / 脱稿 " + ui.loopCfg.get("free") + " 遍（每句 " + ui.loopCfg.total() + " 遍）");
        ui.host.invalidate(); ui.traceState();
    }

    public void openMenu() {
        if (!"practice".equals(ui.cur)) return;
        if (ui.menuOpen) return;
        ui.closeAllModals();
        ui.menuOpen = true; ui.foc = 0;
        ui.traceEvt("menu_open");
        ui.host.invalidate(); ui.traceState();
    }

    public void closeMenu() {
        if (!ui.menuOpen) return;
        ui.menuOpen = false; ui.foc = "practice".equals(ui.cur) ? 1 : 0;
        ui.host.invalidate(); ui.traceState();
    }

    public void menuItem(String key) {
        if (key == null) return;
        ui.traceEvt("menu_item\",\"key\":\"" + ui.esc(key) + "\"");
        ui.menuOpen = false;
        if ("cc".equals(key)) { ui.toggleCC(); ui.foc = 1; }
        else if ("speed".equals(key)) { ui.toggleSpeed(); ui.foc = 1; }
        else if ("word".equals(key)) { ui.foc = 1; ui.enterWordMode(); return; }
        else if ("aiSent".equals(key)) { ui.openAi("sent"); return; }
        else if ("loop".equals(key)) { ui.openLoop(); return; }
        else if ("voice".equals(key)) { ui.openVoice(); return; }
        else if ("hard".equals(key)) { ui.initHardChecked(); ui.show("hard"); return; }
        else if ("quick".equals(key)) { ui.foc = 1; ui.toggleQuickMode(); return; }
        ui.host.invalidate(); ui.traceState();
    }

    public void stepLoop(String key, int d) {
        ui.loopCfg.inc(key, d);
        ui.saveLoopCfg();
        ui.host.invalidate(); ui.traceState();
    }

    public void applyLoopPreset(String csv) {
        if (!ui.loopCfg.applyPreset(csv)) return;
        ui.saveLoopCfg();
        ui.toast("已套用预设：" + ui.loopCfg.slash() + " 遍 / 句");
        ui.host.invalidate(); ui.traceState();
    }

    public void toggleHard(int i) {
        if (i < 0 || i >= ui.hardChecked.length) return;
        ui.hardChecked[i] = !ui.hardChecked[i];
        ui.toast(ui.hardChecked[i] ? "已标记难点，加入单练队列" : "已取消标记");
        ui.host.invalidate(); ui.traceState();
    }

    public int hardCheckedCount() {
        int n = 0;
        for (boolean b : ui.hardChecked) if (b) n++;
        return n;
    }

    public void hardDone() {
        ui.gen++; ui.epoch++;
        ui.P.hardDone();
        ui.P.cc = Steps.CC[ui.P.step];
        ui.saveLast();
        ui.show("practice");
    }
}
