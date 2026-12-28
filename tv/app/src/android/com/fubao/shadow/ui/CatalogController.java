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

/** CatalogController —— 课程目录、字幕与详情在线加载、健康检查与小节数据准备。
 * 从原 Ui 上帝类拆出的独立协作类，通过包级门面引用（ui）读写共享会话状态。
 */
final class CatalogController {
    private final Ui ui;

    CatalogController(Ui ui) { this.ui = ui; }

    Deck loadDeck() {
        try {
            InputStream in = ui.host.ctx().getAssets().open("anki_deck.json");
            ByteArrayOutputStream bo = new ByteArrayOutputStream(262144);
            byte[] b = new byte[16384];
            int n;
            while ((n = in.read(b)) > 0) bo.write(b, 0, n);
            in.close();
            return Deck.parse(new String(bo.toByteArray(), "UTF-8"));
        } catch (Exception e) {
            Log.e(ui.TAG, "loadDeck failed", e);
            return new Deck();
        }
    }

    public void startCatalog() {
        ui.loading = true; ui.loadFailed = false; ui.loadErr = ""; ui.busyMsg = null;
        final long t0 = ui.now();
        ui.host.invalidate(); ui.traceState();
        // v1.4.0+：先自动发现同网段在线服务（UDP 8766），不再依赖写死的局域网 IP
        ui.api.ensureBase(new OnlineApi.Cb<String>() {
            @Override public void ok(String base) { ui.fetchCatalogNow(t0); }
            @Override public void fail(String err) {
                ui.corpusMs = ui.now() - t0; ui.loading = false; ui.loadFailed = true; ui.loadErr = err; ui.lastNetErr = err;
                ui.host.invalidate(); ui.traceState();
            }
        });
    }

    void fetchCatalogNow(final long t0) {
        ui.api.fetchCatalog(new OnlineApi.Cb<Model.Corpus>() {
            @Override public void ok(Model.Corpus c) {
                ui.corpus = c; ui.corpusMs = ui.now() - t0; ui.loading = false; ui.loadFailed = false; ui.onlineCatalogAt = ui.now();
                if (ui.curVideo == null) ui.initTargetFromPrefs();
                if (ui.curSec == null) ui.ensureSec();
                ui.fetchHealth();
                ui.host.invalidate(); ui.traceState();
            }
            @Override public void fail(String err) {
                ui.corpusMs = ui.now() - t0; ui.loading = false; ui.loadFailed = true; ui.loadErr = err; ui.lastNetErr = err;
                ui.host.invalidate(); ui.traceState();
            }
        });
    }

    void initTargetFromPrefs() {
        if (ui.corpus == null || ui.corpus.videos.isEmpty()) return;
        Model.Video v = ui.progress.hasLast() ? ui.corpus.byId(ui.progress.last.vid) : null;
        if (v == null) v = ui.corpus.videos.get(0);
        ui.curVideo = v;
        ui.secIdx = ui.clamp(ui.progress.hasLast() ? ui.progress.last.sec : 0, 0, Math.max(0, v.sections.length - 1));
        ui.ensureSec();
        ui.P.reset(ui.progress.hasLast() ? ui.clamp(ui.progress.last.s, 0, Math.max(0, ui.curSents.length - 1)) : 0,
                ui.progress.hasLast() ? ui.clamp(ui.progress.last.step, 0, 6) : 0);
    }

    public void ensureSec() {
        if (ui.curVideo == null) { ui.curSec = null; ui.curSents = new Model.Sentence[0]; return; }
        if (ui.curVideo.sections == null || ui.curVideo.sections.length == 0) { ui.curSec = null; ui.curSents = new Model.Sentence[0]; return; }
        ui.secIdx = ui.clamp(ui.secIdx, 0, ui.curVideo.sections.length - 1);
        ui.curSec = ui.curVideo.sections[ui.secIdx];
        ui.curSents = ui.curSec.sentences != null ? ui.curSec.sentences : new Model.Sentence[0];
        ui.P.s = ui.curSents.length > 0 ? ui.clamp(ui.P.s, 0, ui.curSents.length - 1) : 0;
    }

    public Model.Sentence curSentence() {
        if (ui.curSents == null || ui.curSents.length == 0) return null;
        return ui.curSents[ui.clamp(ui.P.s, 0, ui.curSents.length - 1)];
    }

    public boolean isVideoLoaded(Model.Video v) {
        return v != null && v.sections != null && v.sections.length > 0 && v.sections[0].sentences != null && v.sections[0].sentences.length > 0;
    }

    public void fetchVideoThen(final String vid, final Runnable then) {
        final Model.Video cur = ui.corpus == null ? null : ui.corpus.byId(vid);
        if (ui.isVideoLoaded(cur)) { then.run(); return; }
        final long t0 = ui.now();
        ui.busyMsg = "正在在线获取字幕与时间轴…";
        ui.busySub = "GET /api/video/" + vid + " · 来自在线服务（不落地本地文件）";
        ui.host.invalidate(); ui.traceState();
        ui.api.fetchVideo(vid, new OnlineApi.Cb<Model.Video>() {
            @Override public void ok(Model.Video v) {
                ui.busyMsg = null;
                ui.videoFetchMs = ui.now() - t0;
                if (ui.corpus != null) {
                    int i = ui.corpus.indexOf(vid);
                    if (i >= 0) ui.corpus.videos.set(i, v);
                    // 同步当前会话引用（curVideo 可能来自进度恢复，尚未带字幕段落）
                    if (ui.curVideo != null && vid.equals(ui.curVideo.id)) {
                        ui.curVideo = v;
                        ui.secIdx = ui.clamp(ui.secIdx, 0, Math.max(0, v.sections == null ? 0 : v.sections.length - 1));
                    }
                }
                ui.host.invalidate(); ui.traceState();
                then.run();
            }
            @Override public void fail(String err) {
                ui.busyMsg = null; ui.lastNetErr = "video: " + err;
                ui.toast("在线获取失败：" + err);
                ui.host.invalidate(); ui.traceState();
            }
        });
    }

    public void fetchHealth() {
        ui.api.fetchHealth(new OnlineApi.Cb<OnlineApi.Health>() {
            @Override public void ok(OnlineApi.Health h) {
                ui.llmChecked = true; ui.llmCheckedAt = ui.now();
                ui.llmVersion = h.version == null ? "" : h.version;
                ui.llmConfigured = h.llmConfigured;
                ui.llmModel = h.llmModel == null ? "" : h.llmModel;
                ui.llmHost = h.llmHost == null ? "" : h.llmHost;
                ui.llmNote = h.llmNote == null ? "" : h.llmNote;
                ui.llmErr = "";
                ui.traceEvt("health\",\"version\":\"" + ui.esc(ui.llmVersion) + "\",\"llm\":" + ui.llmConfigured + ",\"llmModel\":\"" + ui.esc(ui.llmModel) + "\",\"llmHost\":\"" + ui.esc(ui.llmHost) + "\"");
                ui.host.invalidate(); ui.traceState();
            }
            @Override public void fail(String err) {
                ui.llmChecked = true; ui.llmCheckedAt = ui.now(); ui.llmConfigured = false; ui.llmErr = err == null ? "" : err;
                ui.host.invalidate(); ui.traceState();
            }
        });
    }
}
