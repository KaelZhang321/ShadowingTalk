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

/** StudyController —— 语料筛选与档位、今日复习、生词统计词块与分段学习逻辑。
 * 从原 Ui 上帝类拆出的独立协作类，通过包级门面引用（ui）读写共享会话状态。
 */
final class StudyController {
    private final Ui ui;

    StudyController(Ui ui) { this.ui = ui; }

    public void saveProgress() { ui.sp.edit().putString("progress", ui.progress.toJson()).apply(); }

    public List<ReviewQueue.Item> reviewItems() {
        List<ReviewQueue.Item> all = ui.progress.review.all();
        final int td = ui.todayDays();
        Collections.sort(all, new Comparator<ReviewQueue.Item>() {
            @Override public int compare(ReviewQueue.Item a, ReviewQueue.Item b) {
                boolean da = a.dueDay <= td, db = b.dueDay <= td;
                if (da != db) return da ? -1 : 1;
                if (a.dueDay != b.dueDay) return a.dueDay < b.dueDay ? -1 : 1;
                return 0;
            }
        });
        return all;
    }

    public int reviewDueCount() { return ui.progress.review.dueCount(ui.todayDays()); }

    public String reviewLabel(ReviewQueue.Item it) {
        if (it == null) return "";
        int d = it.dueDay - ui.todayDays();
        if (d <= 0) return "今天复习";
        if (d == 1) return "明天复习";
        return d + " 天后复习";
    }

    public String reviewStageLabel(ReviewQueue.Item it) {
        if (it == null) return "";
        int stage = ui.clamp(it.stage, 0, ReviewQueue.STEP_DAYS.length - 1);
        return "第 " + (it.stage + 1) + " 轮 · 间隔 " + ReviewQueue.STEP_DAYS[stage] + " 天";
    }

    public void reviewKnow(int idx) {
        List<ReviewQueue.Item> list = ui.reviewItems();
        if (idx < 0 || idx >= list.size()) return;
        ReviewQueue.Item it = list.get(idx);
        boolean mastered = ui.progress.review.markDone(it.text, ui.todayDays());
        ui.saveProgress();
        if (mastered) {
            // 移出后重建列表：若当前项是最后一项 / 列表已空，把焦点收回到仍可用的节点（回首页）
            int left = ui.progress.reviewCount();
            int maxIdx = left <= 0 ? 0 : left * 3 - 1;
            if (ui.foc > maxIdx) ui.foc = left <= 0 ? 0 : maxIdx;
        }
        ui.traceEvt("review_know\",\"text\":\"" + ui.esc(it.text) + "\",\"mastered\":" + mastered + ",\"left\":" + ui.progress.reviewCount());
        if (mastered) ui.toast("已掌握 · 移出复习队列：「" + ui.shortTxt(it.text, 20) + "」");
        else ui.toast("记住了 · " + ui.progress.review.label(it.text, ui.todayDays()));
        ui.host.invalidate(); ui.traceState();
    }

    public void reviewForgot(int idx) {
        List<ReviewQueue.Item> list = ui.reviewItems();
        if (idx < 0 || idx >= list.size()) return;
        ReviewQueue.Item it = list.get(idx);
        ui.progress.review.markAgain(it.text, ui.todayDays());
        ui.saveProgress();
        ui.traceEvt("review_forgot\",\"text\":\"" + ui.esc(it.text) + "\",\"due\":" + it.dueDay);
        ui.toast("忘了 · 已放回「今天复习」：" + ui.shortTxt(it.text, 20));
        ui.host.invalidate(); ui.traceState();
    }

    public void playReviewItem(int idx) {
        List<ReviewQueue.Item> list = ui.reviewItems();
        if (idx < 0 || idx >= list.size()) return;
        final ReviewQueue.Item it = list.get(idx);
        if (it.vid == null || it.vid.isEmpty() || ui.corpus == null || ui.corpus.byId(it.vid) == null) {
            ui.toast("该复习项没有关联原句（可直接用「记住了 / 忘了」推进复习）");
            return;
        }
        ui.fetchVideoThen(it.vid, new Runnable() {
            @Override public void run() {
                Model.Video v = ui.corpus.byId(it.vid);
                if (v == null || v.sections == null || it.sec < 0 || it.sec >= v.sections.length) { ui.toast("复习项原句所在小节已不可用"); return; }
                Model.Section sec = v.sections[it.sec];
                if (sec.sentences == null || sec.sentences.length == 0) { ui.toast("复习项原句尚未加载，请稍后再试"); return; }
                int si = ui.clamp(it.si, 0, sec.sentences.length - 1);
                String needle = it.text == null ? "" : it.text.toLowerCase();
                if (!needle.isEmpty()) {
                    for (int i = 0; i < sec.sentences.length; i++) {
                        String tx = sec.sentences[i].text;
                        if (tx != null && tx.toLowerCase().contains(needle)) { si = i; break; }
                    }
                }
                ui.playReviewSentence(v.id, sec.sentences[si], it.text);
            }
        });
    }

    // ------------------------------------------------------------ Mac 同步复习（FSRS-6）

    public void toggleReviewSource() {
        ui.srsSyncMode = !ui.srsSyncMode;
        ui.pageScroll = 0;
        ui.foc = 0;
        if (ui.srsSyncMode && ui.srsSyncItems.isEmpty()) fetchSrsSync();
        ui.traceEvt("review_source\",\"mode\":\"" + (ui.srsSyncMode ? "mac_srs" : "local") + "\"");
        ui.host.invalidate();
        ui.traceState();
    }

    public void fetchSrsSync() {
        if (ui.srsSyncLoading) return;
        ui.srsSyncLoading = true;
        ui.srsSyncStatus = "正在从服务端拉取 Mac 同步卡片…";
        ui.host.invalidate();
        ui.api.fetchSrs(new OnlineApi.Cb<List<OnlineApi.SrsItem>>() {
            @Override public void ok(List<OnlineApi.SrsItem> v) {
                ui.srsSyncLoading = false;
                ui.srsSyncItems.clear();
                if (v != null) ui.srsSyncItems.addAll(v);
                sortSrsSyncItems();
                int due = 0;
                for (OnlineApi.SrsItem it : ui.srsSyncItems) if (it.dueDay <= ui.todayDays()) due++;
                ui.srsSyncStatus = "共 " + ui.srsSyncItems.size() + " 张卡 · 到期 " + due + " 张";
                if (ui.foc >= ui.srsSyncItems.size() * 4 + 3) ui.foc = 0;
                ui.traceEvt("srs_sync_fetch\",\"count\":" + ui.srsSyncItems.size() + ",\"due\":" + due);
                ui.host.invalidate();
                ui.traceState();
            }
            @Override public void fail(String err) {
                ui.srsSyncLoading = false;
                ui.srsSyncStatus = "同步拉取失败：" + err + "（点「刷新」重试）";
                ui.toast("Mac 复习牌组拉取失败：" + err);
                ui.host.invalidate();
                ui.traceState();
            }
        });
    }

    private void sortSrsSyncItems() {
        final int td = ui.todayDays();
        Collections.sort(ui.srsSyncItems, new Comparator<OnlineApi.SrsItem>() {
            @Override public int compare(OnlineApi.SrsItem a, OnlineApi.SrsItem b) {
                boolean da = a.dueDay <= td, db = b.dueDay <= td;
                if (da != db) return da ? -1 : 1;
                if (a.dueDay != b.dueDay) return a.dueDay < b.dueDay ? -1 : 1;
                return a.front.compareToIgnoreCase(b.front);
            }
        });
    }

    public void srsSyncPlay(int idx) {
        if (idx < 0 || idx >= ui.srsSyncItems.size()) return;
        final OnlineApi.SrsItem it = ui.srsSyncItems.get(idx);
        if (it.vid == null || it.vid.isEmpty()) {
            ui.toast("「" + ui.shortTxt(it.front, 18) + "」未绑定原声出处（可直接看释义评分）");
            return;
        }
        String text = (it.sourceSentence != null && !it.sourceSentence.trim().isEmpty()) ? it.sourceSentence : it.front;
        int start = Math.max(0, it.startMs);
        int end = it.endMs > start ? it.endMs : start + 2500;
        Model.Sentence s = new Model.Sentence(text, start, end, end - start, new Model.Word[0], new Model.Change[0], new String[0]);
        playReviewSentence(it.vid, s, it.front);
    }

    public void srsSyncGrade(final int idx, int rating) {
        if (idx < 0 || idx >= ui.srsSyncItems.size()) return;
        final OnlineApi.SrsItem target = ui.srsSyncItems.get(idx);
        ui.srsSyncStatus = "正在提交 FSRS 评分…";
        ui.api.rateSrs(target, rating, new OnlineApi.Cb<OnlineApi.SrsItem>() {
            @Override public void ok(OnlineApi.SrsItem v) {
                for (int i = 0; i < ui.srsSyncItems.size(); i++) {
                    if (ui.srsSyncItems.get(i).id.equals(v.id)) { ui.srsSyncItems.set(i, v); break; }
                }
                sortSrsSyncItems();
                int due = 0;
                for (OnlineApi.SrsItem it : ui.srsSyncItems) if (it.dueDay <= ui.todayDays()) due++;
                ui.srsSyncStatus = "共 " + ui.srsSyncItems.size() + " 张卡 · 到期 " + due + " 张";
                int maxFocus = ui.srsSyncItems.isEmpty() ? 0 : (ui.srsSyncItems.size() * 4 - 1);
                if (ui.foc > maxFocus) ui.foc = maxFocus;
                ui.traceEvt("srs_sync_rate\",\"text\":\"" + ui.esc(target.front) + "\",\"rating\":" + rating + ",\"dueDay\":" + v.dueDay);
                if (rating == 1) ui.toast("不认识 · 已记录遗忘并同步 Mac（保留在今天队列，稍后重练）");
                else if (v.dueDay <= ui.todayDays()) ui.toast("模糊 · 已保留在今天复习队列（Mac 同步完成）");
                else ui.toast("认识 · 已同步 Mac · " + (v.dueDay - ui.todayDays()) + " 天后再见");
                ui.host.invalidate();
                ui.traceState();
            }
            @Override public void fail(String err) {
                ui.srsSyncStatus = "评分同步失败：" + err;
                ui.toast("评分同步失败：" + err);
                ui.host.invalidate();
                ui.traceState();
            }
        });
    }

    void playReviewSentence(final String vid, final Model.Sentence s, final String label) {
        Runnable start = new Runnable() {
            @Override public void run() {
                if (!ui.player.isPrepared()) { ui.toast("在线流未就绪，请再按一次「原声带读」"); return; }
                int lead = Math.min(ui.LEAD_MS, Math.max(0, s.startMs));
                ui.player.startAt(Math.max(0, s.startMs - lead), 1f);
                ui.oneShotUntil = ui.now() + (long) (lead + s.durMs + ui.TAIL_MS);
                ui.traceEvt("review_play\",\"vid\":\"" + ui.esc(vid) + "\",\"startMs\":" + s.startMs + ",\"durMs\":" + s.durMs + ",\"text\":\"" + ui.esc(label == null ? "" : label) + "\"");
                ui.toast("原声带读：" + (label == null || label.isEmpty() ? s.text : label) + " · " + Fmt.fmtSec(s.startMs / 1000) + "–" + Fmt.fmtSec(s.endMs / 1000));
                ui.host.invalidate(); ui.traceState();
            }
        };
        if (ui.streamReady && vid.equals(ui.streamVid) && ui.player.isPrepared()) { start.run(); return; }
        ui.startStreamOpen(vid, start);   // 只为试听开流，不改 curVideo / 不覆盖跟读位置
    }

    public String levelName() {
        return ui.userLevel == 1 ? "泛听档" : ui.userLevel == 2 ? "精练档" : ui.userLevel == 3 ? "暂缓档" : "未测";
    }

    public String levelDesc() {
        switch (ui.userLevel) {
            case 1: return "能听懂 90%+：推荐全部难度（A2 / B1 / B2），泛听与精练都可以";
            case 2: return "能听懂 70–90%：推荐 A2 / B1，语料册自动隐藏 B2";
            case 3: return "能听懂不足 70%：只推 A2，先打基础、暂缓更难材料";
            default: return "尚未自测：做 3 句听力自测后，语料册自动隐藏太难的内容";
        }
    }

    public void pickLevel(int lv) {
        if (lv < 1 || lv > 3) return;
        ui.userLevel = lv;
        ui.shelfShowAll = false;
        if (!Shelf.ALL.equals(ui.shelfLevel) && !ui.levelAllowsLevel(ui.shelfLevel)) ui.shelfLevel = Shelf.ALL;
        ui.sp.edit().putInt("user_level", ui.userLevel).putBoolean("shelf_show_all", false).apply();
        ui.traceEvt("level_pick\",\"level\":" + ui.userLevel + ",\"shelfLevel\":\"" + ui.esc(ui.shelfLevel) + "\"");
        ui.toast("已设定「" + ui.levelName() + "」· " + ui.levelDesc());
        ui.pageScroll = 0;
        ui.host.invalidate(); ui.traceState();
    }

    public void toggleShelfShowAll() {
        ui.shelfShowAll = !ui.shelfShowAll;
        if (!ui.shelfShowAll && !Shelf.ALL.equals(ui.shelfLevel) && !ui.levelAllowsLevel(ui.shelfLevel)) ui.shelfLevel = Shelf.ALL;
        ui.sp.edit().putBoolean("shelf_show_all", ui.shelfShowAll).apply();
        ui.traceEvt("shelf_show_all\",\"on\":" + ui.shelfShowAll + ",\"level\":" + ui.userLevel);
        ui.toast(ui.shelfShowAll ? "语料册显示全部难度（忽略档位隐藏）" : "语料册按「" + ui.levelName() + "」隐藏太难内容");
        ui.pageScroll = 0;
        ui.host.invalidate(); ui.traceState();
    }

    /** 档位是否允许出现该 CEFR 分级：未测或开启「显示全部」时全部允许。 */
    public boolean levelAllowsLevel(String lv) {
        if (ui.shelfShowAll || ui.userLevel == 0 || lv == null) return true;
        if (ui.userLevel == 1) return true;
        if (ui.userLevel == 2) return !"B2".equals(lv);
        return "A2".equals(lv);
    }

    public List<Model.Video> shelfVideos() {
        List<Model.Video> out = new ArrayList<Model.Video>();
        if (ui.corpus == null) return out;
        List<Model.Video> all = Shelf.list(ui.corpus, ui.shelfSrc, ui.shelfLevel, ui.shelfDur, ui.shelfTopic, ui.shelfOnlyPlayable);
        for (Model.Video v : all) if (ui.levelAllowsLevel(v.level)) out.add(v);
        return out;
    }

    public int shelfHiddenCount() {
        if (ui.corpus == null || ui.shelfShowAll || ui.userLevel == 0) return 0;
        List<Model.Video> all = Shelf.list(ui.corpus, ui.shelfSrc, ui.shelfLevel, ui.shelfDur, ui.shelfTopic, ui.shelfOnlyPlayable);
        int h = 0;
        for (Model.Video v : all) if (!ui.levelAllowsLevel(v.level)) h++;
        return h;
    }

    public List<Model.Sentence> levelSentences() {
        List<Model.Sentence> out = new ArrayList<Model.Sentence>();
        if (ui.curSents != null) for (Model.Sentence s : ui.curSents) { out.add(s); if (out.size() >= 3) break; }
        return out;
    }

    public void openLevelTest() {
        if (ui.corpus == null) return;
        if (ui.curSents != null && ui.curSents.length > 0) { ui.show("level"); return; }
        if (ui.curVideo == null) {
            if (ui.corpus.videos.isEmpty()) return;
            ui.curVideo = ui.corpus.videos.get(0); ui.secIdx = 0; ui.ensureSec();
        }
        final String vid = ui.curVideo.id;
        ui.fetchVideoThen(vid, new Runnable() {
            @Override public void run() { ui.ensureSec(); ui.show("level"); }
        });
    }

    /** 定级页「试听」：播当前小节自测句原声（不改跟读位置与步骤）。 */
    public void playLevelSentence(int idx) {
        List<Model.Sentence> ls = ui.levelSentences();
        if (idx < 0 || idx >= ls.size() || ui.curVideo == null) return;
        ui.playReviewSentence(ui.curVideo.id, ls.get(idx), "自测第 " + (idx + 1) + " 句");
    }

    public void buildWordsCache() {
        ui.wordsCache.clear();
        ui.wordsItemsShown = 0;
        List<String[]> out = ui.wordsCache;
        String note = "";
        if (ui.wordsTab == 0) {
            List<String> keys = ui.vocab.keys();
            for (String k : keys) {
                WordResolver.WordInfo r = WordResolver.resolve(ui.deck, k);
                Deck.Entry e = r.e;
                int st = ui.vocab.get(k) != null ? ui.vocab.get(k).st : 0;
                out.add(new String[]{k, e != null ? e.p : "", e != null ? e.zh : "（内置库未收录）", "生词本 · " + VocabBook.dueLabel(st), st >= 2 ? "teal" : "violet", k});
            }
        } else if (ui.wordsTab == 1) {
            java.util.HashSet<String> seen = new java.util.HashSet<String>();
            for (Model.Sentence s : ui.curSents) ui.addWordsFromSentence(s, seen, out);
        } else if (ui.wordsTab == 2 && ui.curVideo != null) {
            java.util.HashSet<String> seen = new java.util.HashSet<String>();
            for (Model.Section sec : ui.curVideo.sections) for (Model.Sentence s : sec.sentences) ui.addWordsFromSentence(s, seen, out);
        } else {
            List<String> ks = new ArrayList<String>(ui.deck.words.keySet());
            java.util.Collections.sort(ks);
            for (String k : ks) {
                Deck.Entry e = ui.deck.words.get(k);
                if (e == null || e.fx) continue;
                out.add(new String[]{k, e.p, e.zh, e.r.length > 0 ? "词根拆解" : "语境记忆", e.r.length > 0 ? "teal" : "muted", k});
            }
        }
        int total = out.size();
        if (total > 90) {
            while (out.size() > 90) out.remove(out.size() - 1);
            ui.infoExtra = "limit";
        } else ui.infoExtra = "";
        ui.wordsItemsShown = out.size();
        ui.wordsTotal = total;
    }

    void addWordsFromSentence(Model.Sentence s, java.util.HashSet<String> seen, List<String[]> out) {
        for (Model.Word w : s.words) {
            WordResolver.WordInfo r = WordResolver.resolve(ui.deck, w.w);
            if (r.key == null || r.e == null || r.e.fx) continue;
            if (seen.contains(r.key)) continue;
            seen.add(r.key);
            out.add(new String[]{r.raw, r.e.p, r.e.zh, r.e.r.length > 0 ? "词根拆解" : "语境记忆", r.e.r.length > 0 ? "teal" : "muted", r.key});
        }
    }

    /** 小结页「加入明日复习队列」：记录来源视频 / 小节 / 命中句序号，次日到期后可原声带读。 */
    public void toggleReviewChunk(String c) {
        if (c == null || c.trim().isEmpty()) return;
        int today = ui.todayDays();
        boolean added;
        if (ui.progress.review.contains(c)) {
            ui.progress.review.remove(c);
            added = false;
        } else {
            String vid = ui.curVideo != null ? ui.curVideo.id : ui.progress.last.vid;
            int sec = ui.curVideo != null ? ui.secIdx : ui.progress.last.sec;
            int si = 0;
            String low = c.toLowerCase();
            for (int i = 0; i < ui.curSents.length; i++) {
                String tx = ui.curSents[i].text;
                if (tx != null && tx.toLowerCase().contains(low)) { si = i; break; }
            }
            added = ui.progress.review.add(c, vid, sec, si, today);
        }
        ui.saveProgress();
        ui.traceEvt("chunk_review\",\"text\":\"" + ui.esc(c) + "\",\"added\":" + added + ",\"count\":" + ui.progress.reviewCount() + ",\"due\":" + ui.reviewDueCount());
        ui.toast(added ? "已加入明日复习队列 · 明天以「原声带读」出现" : "已从复习队列移除");
        ui.host.invalidate(); ui.traceState();
    }

    public List<String> chunkList() {
        List<String> chunks = new ArrayList<String>();
        java.util.HashSet<String> seen = new java.util.HashSet<String>();
        for (Model.Sentence s : ui.curSents) {
            if (s.chunks == null) continue;
            for (String c : s.chunks) {
                String k = c.toLowerCase();
                if (seen.contains(k)) continue;
                seen.add(k); chunks.add(c);
                if (chunks.size() >= 5) return chunks;
            }
        }
        return chunks;
    }
}
