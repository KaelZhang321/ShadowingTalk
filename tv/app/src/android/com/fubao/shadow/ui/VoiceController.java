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

/** VoiceController —— 语音指令浮层、系统语音识别结果映射执行与外部深链/语音搜索。
 * 从原 Ui 上帝类拆出的独立协作类，通过包级门面引用（ui）读写共享会话状态。
 */
final class VoiceController {
    private final Ui ui;

    VoiceController(Ui ui) { this.ui = ui; }

    public void openVoice() {
        if (ui.busyMsg != null || ui.isLoading()) return;
        if (ui.P.recording) { ui.toast("录音中 · 先按 OK 结束录音再用语音指令"); return; }
        if (ui.voiceOpen) return;
        ui.closeAllModals();
        ui.pendingVoice = null;
        ui.voiceOpen = true; ui.voiceListening = true; ui.voiceText = ""; ui.voicePartial = ""; ui.voiceErr = ""; ui.voiceSay = ""; ui.foc = 0;
        ui.voiceTries++;
        ui.traceEvt("voice_open\",\"page\":\"" + ui.esc(ui.cur) + "\"");
        ui.host.invalidate(); ui.traceState();
        ui.host.startVoiceRecognition();
    }

    public void closeVoice() {
        if (!ui.voiceOpen && !ui.voiceListening) return;
        ui.voiceOpen = false; ui.voiceListening = false; ui.voicePartial = "";
        ui.host.stopVoiceRecognition();
        if (!ui.anyModal()) ui.foc = "practice".equals(ui.cur) ? 1 : 0;
        ui.host.invalidate(); ui.traceState();
    }

    public void retryVoice() {
        ui.voiceOpen = true; ui.voiceListening = true; ui.voicePartial = ""; ui.voiceErr = ""; ui.voiceText = ""; ui.voiceSay = ""; ui.foc = 0;
        ui.voiceTries++;
        ui.traceEvt("voice_retry");
        ui.host.invalidate(); ui.traceState();
        ui.host.startVoiceRecognition();
    }

    void openSystemAssistantAction() {
        boolean ok = ui.host.openSystemAssistant();
        ui.traceEvt("voice_system\",\"ok\":" + ok);
        ui.toast(ok ? "已调起电视系统智能助手" : "这台电视未提供系统智能助手入口（ACTION_ASSIST 无响应）");
    }

    public void onVoicePartial(String t) {
        if (!ui.voiceOpen && !ui.voiceListening) return;
        ui.voicePartial = t == null ? "" : t;
        ui.host.invalidate();
    }

    public void onVoiceError(int code, String msg) {
        ui.traceEvt("voice_error\",\"code\":" + code + ",\"msg\":\"" + ui.esc(msg) + "\"");
        ui.voiceListening = false; ui.voicePartial = "";
        if (!ui.voiceOpen) { ui.toast("语音识别：" + msg); return; }
        ui.voiceErr = msg;
        ui.host.invalidate(); ui.traceState();
    }

    public void onVoiceResult(String text) {
        String t = text == null ? "" : text.trim();
        ui.traceEvt("voice_result\",\"text\":\"" + ui.esc(t) + "\"");
        VoiceCommands.Cmd c = VoiceCommands.parse(t);
        if (!ui.voiceOpen) {
            // 来自系统意图（MEDIA_PLAY_FROM_SEARCH / ACTION_SEARCH）或超时后的识别结果
            ui.voiceListening = false; ui.voicePartial = "";
            if ("unknown".equals(c.action) || "help".equals(c.action)) {
                if (!"practice".equals(ui.cur)) ui.navigate("practice");
                ui.voiceOpen = true; ui.voiceText = t;                 ui.voiceErr = "没有匹配到指令" + (t.isEmpty() ? "（没有听清）" : "「" + t + "」");
                ui.voiceSay = "换一种说法，或点「交给电视助手」；示例：跟读评分 / 重听原句 / 下一句 / 解释整句 / 查词 abandon / 关闭字幕 / 语速慢一点 / 回首页 / 泛听模式 / 快练 / 开始复习";
                ui.foc = 0; ui.host.invalidate(); ui.traceState();
                return;
            }
            ui.voiceTries++;
            if ("system".equals(c.action)) {
                ui.traceEvt("voice_action\",\"cmd\":\"system\",\"ok\":true,\"src\":\"intent\"");
                ui.openSystemAssistantAction();
                return;
            }
            boolean ok = ui.executeVoice(c);
            ui.traceEvt("voice_action\",\"cmd\":\"" + ui.esc(c.toString()) + "\",\"ok\":" + ok + ",\"src\":\"intent\"");
            if (ok) { ui.voiceOks++; ui.toast("语音指令：" + ui.labelOf(c) + (t.isEmpty() ? "" : "（“" + t + "”）")); }
            return;
        }
        ui.voiceListening = false; ui.voicePartial = ""; ui.voiceText = t; ui.voiceErr = ""; ui.voiceSay = "";
        ui.host.stopVoiceRecognition(); // 点选示例指令/收到结果时先停麦，避免迟到的识别结果二次触发
        if (t.isEmpty() || "unknown".equals(c.action)) {
            ui.voiceErr = "没有匹配到指令" + (t.isEmpty() ? "（没有听清）" : "「" + t + "」");
            ui.voiceSay = "换一种说法，或点「交给电视助手」用电视自带 AI；示例：跟读评分 / 重听原句 / 下一句 / 解释整句 / 查词 abandon / 关闭字幕 / 语速慢一点 / 回首页 / 泛听模式 / 快练 / 开始复习";
            ui.host.invalidate(); ui.traceState();
            return;
        }
        if ("help".equals(c.action)) {
            ui.voiceSay = "可以说：跟读评分 / 重听原句 / 暂停 / 继续 / 下一句 / 上一句 / 解释整句 / 查词 abandon / 打开字幕 / 关闭字幕 / 语速慢一点 / 复读次数 / 选词 / 回首页 / 生词本 / 泛听模式 / 快练 / 开始复习 / 记住了 / 忘了 / 听力自测 / 打开电视助手";
            ui.host.invalidate(); ui.traceState();
            return;
        }
        if ("system".equals(c.action)) {
            ui.traceEvt("voice_action\",\"cmd\":\"system\",\"ok\":true");
            ui.closeVoice();
            ui.openSystemAssistantAction();
            return;
        }
        boolean ok = ui.executeVoice(c);
        ui.traceEvt("voice_action\",\"cmd\":\"" + ui.esc(c.toString()) + "\",\"ok\":" + ok + ",\"text\":\"" + ui.esc(t) + "\"");
        if (ok) {
            ui.voiceOks++;
            ui.closeVoice();
            ui.toast("语音指令：" + ui.labelOf(c) + "（“" + t + "”）");
        } else {
            ui.voiceErr = "「" + ui.labelOf(c) + "」当前不可用：可能尚未进入跟读主屏，或还没有选中单词";
            ui.host.invalidate(); ui.traceState();
        }
    }

    String labelOf(VoiceCommands.Cmd c) {
        String a = c.action, arg = c.arg;
        if ("lookup".equals(a)) return "查词 " + arg;
        if ("replay".equals(a)) return "重听当前句";
        if ("shadow".equals(a)) return "跟读评分";
        if ("score".equals(a)) return "查看评分";
        if ("record".equals(a)) return "开始/结束录音";
        if ("pause".equals(a)) return "暂停";
        if ("play".equals(a)) return "播放/继续";
        if ("next".equals(a)) return "下一句";
        if ("prev".equals(a)) return "上一句";
        if ("nextSection".equals(a)) return "下一节";
        if ("aiSent".equals(a)) return "AI 讲整句";
        if ("aiWord".equals(a)) return "AI 解析单词";
        if ("cc".equals(a)) return "on".equals(arg) ? "打开字幕" : "off".equals(arg) ? "关闭字幕" : "切换字幕";
        if ("speed".equals(a)) return "slow".equals(arg) ? "语速 0.8x" : "fast".equals(arg) ? "语速 1.0x" : "切换语速";
        if ("loop".equals(a)) return "复读次数";
        if ("hard".equals(a)) return "难点屏";
        if ("enterWord".equals(a)) return "选词查词";
        if ("section".equals(a)) return "句子清单";
        if ("summary".equals(a)) return "小节小结";
        if ("home".equals(a)) return "回首页";
        if ("shelf".equals(a)) return "在线语料册";
        if ("words".equals(a)) return "生词本";
        if ("stats".equals(a)) return "学习记录";
        if ("settings".equals(a)) return "设置与诊断";
        if ("back".equals(a)) return "返回";
        if ("system".equals(a)) return "电视系统助手";
        if ("help".equals(a)) return "指令帮助";
        if ("listen".equals(a)) return "泛听模式";
        if ("quick".equals(a)) return "快练 3 步";
        if ("review".equals(a)) return "今日复习";
        if ("remember".equals(a)) return "记住了";
        if ("forgot".equals(a)) return "忘了";
        if ("level".equals(a)) return "听力自测定级";
        if ("plan".equals(a)) return "8 周计划";
        return a;
    }

    boolean executeVoice(VoiceCommands.Cmd c) {
        String a = c.action, arg = c.arg;
        boolean practiceAct = "replay".equals(a) || "shadow".equals(a) || "record".equals(a) || "next".equals(a) || "prev".equals(a)
                || "hard".equals(a) || "enterWord".equals(a) || "aiSent".equals(a) || "play".equals(a) || "score".equals(a);
        if (practiceAct && !"practice".equals(ui.cur)) {
            ui.pendingVoice = c;
            boolean ready = ui.curVideo != null && ui.isVideoLoaded(ui.curVideo) && ui.curSents != null && ui.curSents.length > 0;
            if (ready) ui.show("practice"); else ui.showPracticeFromCurrent();
            return true;
        }
        switch (a) {
            case "lookup": {
                WordResolver.WordInfo info = WordResolver.resolve(ui.deck, arg);
                if (info == null || info.raw == null || info.raw.isEmpty()) { ui.toast("查词失败：「" + arg + "」"); return false; }
                if (ui.curVideo == null && ui.corpus != null && !ui.corpus.videos.isEmpty()) { ui.curVideo = ui.corpus.videos.get(0); ui.secIdx = 0; ui.ensureSec(); }
                ui.openWordByText(arg, null, "voice");
                return true;
            }
            case "replay": if (!ui.ensurePracticeQuick()) return false; ui.replay(); return true;
            case "shadow": if (!ui.ensurePracticeQuick()) return false; ui.startShadow(); return true;
            case "score":
                if (ui.lastScore == null) { if (!ui.ensurePracticeQuick()) return false; ui.toast("还没有评分：按「跟读」录一遍，或说「开始跟读」"); return true; }
                if (ui.curSents == null || ui.curSents.length == 0) return false;
                ui.show("compare"); return true;
            case "record": if (!ui.ensurePracticeQuick()) return false; ui.toggleRec(); return true;
            case "pause":
                if ("practice".equals(ui.cur) && ui.P.playing && !ui.P.paused) { ui.togglePlay(); return true; }
                ui.toast("当前没有在播放的原声"); return true;
            case "play":
                if (!"practice".equals(ui.cur)) { if (!ui.ensurePracticeQuick()) return false; return true; }
                if (!ui.P.playing || ui.P.paused) ui.togglePlay();
                return true;
            case "next": if (!ui.ensurePracticeQuick()) return false; ui.nextSent(); return true;
            case "prev": if (!ui.ensurePracticeQuick()) return false; ui.prevSent(); return true;
            case "nextSection": ui.startNextSection(); return true;
            case "aiSent": if (!ui.ensurePracticeQuick()) return false; ui.openAi("sent"); return true;
            case "aiWord":
                if (ui.wordInfo == null) { ui.toast("还没有选中单词：先用「选词查词」选词，或直接说「查词 abandon」"); return false; }
                ui.openAi("word"); return true;
            case "cc":
                if ("on".equals(arg)) ui.setCC(true);
                else if ("off".equals(arg)) ui.setCC(false);
                else if ("practice".equals(ui.cur)) ui.toggleCC();
                else { ui.toast("请先进入跟读主屏再切换字幕"); return false; }
                return true;
            case "speed":
                if ("slow".equals(arg)) ui.setSpeed(0.8f);
                else if ("fast".equals(arg)) ui.setSpeed(1f);
                else if ("practice".equals(ui.cur)) ui.toggleSpeed();
                else { ui.toast("请先进入跟读主屏再切换语速"); return false; }
                return true;
            case "loop": ui.openLoop(); return true;
            case "hard":
                if (!ui.ensurePracticeQuick()) return false;
                ui.initHardChecked(); ui.show("hard"); return true;
            case "enterWord": if (!ui.ensurePracticeQuick()) return false; if (!ui.wordMode) ui.enterWordMode(); return true;
            case "section":
                if (ui.curVideo == null) return false;
                ui.navigate("section"); return true;
            case "summary": ui.navigate("summary"); return true;
            case "home": ui.show("home"); return true;
            case "shelf": ui.show("shelf"); return true;
            case "words": if (ui.corpus == null) return false; ui.show("words"); return true;
            case "stats": if (ui.corpus == null) return false; ui.show("stats"); return true;
            case "settings": if (ui.corpus == null) return false; ui.show("settings"); return true;
            case "listen": if (ui.corpus == null) return false; ui.openListen(); return true;
            case "quick":
                if ("practice".equals(ui.cur)) { ui.toggleQuickMode(); return true; }
                if (!ui.ensurePracticeQuick()) return false;
                ui.toggleQuickMode(); return true;
            case "review":
                if (ui.corpus == null) return false;
                ui.show("review"); return true;
            case "remember":
                if (!"review".equals(ui.cur)) {
                    if (ui.progress.reviewCount() == 0) { ui.toast("复习队列为空：在小节小结里把高频词块加入明日复习"); return true; }
                    ui.show("review");
                }
                ui.reviewKnow(0); return true;
            case "forgot":
                if (!"review".equals(ui.cur)) {
                    if (ui.progress.reviewCount() == 0) { ui.toast("复习队列为空：在小节小结里把高频词块加入明日复习"); return true; }
                    ui.show("review");
                }
                ui.reviewForgot(0); return true;
            case "level": ui.openLevelTest(); return true;
            case "plan": if (ui.corpus == null) return false; ui.show("stats"); return true;
            case "back": ui.handleBack(); return true;
            default: return false;
        }
    }

    public void onDeepLink(String uri) {
        if (uri == null) return;
        ui.traceEvt("deeplink\",\"uri\":\"" + ui.esc(uri) + "\"");
        String s = uri.trim();
        int i = s.indexOf("://");
        if (i >= 0) s = s.substring(i + 3);
        String query = "";
        int q = s.indexOf('?');
        if (q >= 0) { query = s.substring(q + 1); s = s.substring(0, q); }
        while (s.endsWith("/")) s = s.substring(0, s.length() - 1);
        s = s.toLowerCase(java.util.Locale.US);
        String page = s, arg = "";
        int sl = s.indexOf('/');
        if (sl >= 0) { page = s.substring(0, sl); arg = s.substring(sl + 1); }
        if ("open".equals(page) || "page".equals(page) || "go".equals(page)) { page = arg; arg = ""; }
        int pi = query.indexOf("page=");
        if (pi >= 0) {
            String v = query.substring(pi + 5);
            int amp = v.indexOf('&');
            if (amp >= 0) v = v.substring(0, amp);
            page = v.toLowerCase(java.util.Locale.US);
        }
        if (ui.corpus == null) { ui.toast("语料尚未加载完成，请稍后再试"); return; }
        if ("video".equals(page) && !arg.isEmpty()) {
            Model.Video v = ui.corpus.byId(arg);
            if (v != null) { ui.curVideo = v; ui.secIdx = 0; ui.ensureSec(); ui.navigate("video"); return; }
        }
        if ("shadow".equals(page) || "follow".equals(page)) {
            if (!"practice".equals(ui.cur)) ui.navigate("practice");
            ui.host.postDelayed(new Runnable() {
                @Override public void run() { if ("practice".equals(ui.cur) && !ui.P.recording) ui.startShadow(); }
            }, 800);
            return;
        }
        if ("listen".equals(page)) { ui.openListen(); return; }
        if ("level".equals(page)) { ui.openLevelTest(); return; }
        if ("score".equals(page)) {
            if (ui.lastScore != null && ui.curSents != null && ui.curSents.length > 0) { ui.show("compare"); return; }
            ui.toast("还没有评分：进入跟读主屏按「跟读」录一遍");
            ui.navigate("practice");
            return;
        }
        boolean known = false;
        for (String p : ui.PAGES) if (p.equals(page)) { known = true; break; }
        if (known) { ui.navigate(page); return; }
        ui.toast("无法识别的链接：" + uri);
    }
}
