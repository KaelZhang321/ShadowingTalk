package com.fubao.shadow.data;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;

import com.fubao.shadow.core.CorpusParser;
import com.fubao.shadow.core.Json;
import com.fubao.shadow.core.Model;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.HttpURLConnection;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.net.SocketException;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Enumeration;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * 在线数据服务客户端：语料目录 / 单视频全文 / 音频流地址全部在运行时向在线服务请求，
 * 客户端不保存任何视频、字幕或音频文件（仅内存缓存）。
 */
public final class OnlineApi {
    /**
     * v1.4.1+：运行时只有云服务器与 Android TV，不再依赖任何本地电脑。
     * 内置云端默认地址；启动顺序：手动保存地址 → UDP 8766 局域网发现 → 内置云端地址。
     * 也可通过 TV 设置页「服务地址与连接」（或遥控器设置键）与 Intent extra "base_url" 手动指定。
     */
    public static final String DEFAULT_BASE = "";
    public static final String CLOUD_BASE = "http://152.136.109.23:8765";
    public static final int DISCOVERY_PORT = 8766;
    public static final String PREF = "shadow_prefs";
    public static final String KEY_BASE = "base_url";
    public static final String KEY_SOURCE = "base_source";

    public interface Cb<T> { void ok(T v); void fail(String err); }

    public static final class StreamInfo {
        public String url = "";
        public String format = "";
        public int resolveMs;
        public int expiresInSec;
        public boolean cached;
        public String proxy = "";
    }

    /** GET /api/health：服务端状态与 LLM 配置（是否已配置 / 模型 / 上游主机，不含 Key）。 */
    public static final class Health {
        public boolean ok;
        public String version = "", service = "";
        public boolean llmConfigured = false;
        public String llmModel = "", llmHost = "", llmNote = "";
    }

    /** POST /api/ai 的返回：LLM 生成的解析文本与来源模型。 */
    public static final class AiResp {
        public String text = "", model = "", source = "llm";
        public int ms;
        public int chars;
    }

    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService pool = Executors.newFixedThreadPool(3);
    private final Context ctx;

    public OnlineApi(Context ctx) { this.ctx = ctx.getApplicationContext(); }

    private static String norm(String b) {
        if (b == null) return "";
        String v = b.trim();
        while (v.endsWith("/")) v = v.substring(0, v.length() - 1);
        return v;
    }

    /** 当前有效服务地址：未手动设置时返回内置云端默认地址。 */
    public String base() {
        SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
        String b = norm(sp.getString(KEY_BASE, DEFAULT_BASE));
        return b.isEmpty() ? CLOUD_BASE : b;
    }

    /** 仅返回手动保存的地址（含局域网发现结果），未保存时为空。 */
    public String savedBase() {
        return norm(ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).getString(KEY_BASE, DEFAULT_BASE));
    }

    /** 地址来源：manual（手动）/ lan（局域网发现）/ cloud（内置云端）。 */
    public String baseSource() {
        String s = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).getString(KEY_SOURCE, "cloud");
        return s == null || s.isEmpty() ? "cloud" : s;
    }

    public void setBase(String b) {
        String v = norm(b);
        if (v.isEmpty()) return;
        ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit()
                .putString(KEY_BASE, v).putString(KEY_SOURCE, "manual").apply();
    }

    /** 清除已保存地址，恢复到内置云端默认地址并重新走自动发现。 */
    public void clearBase() {
        ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit()
                .remove(KEY_BASE).remove(KEY_SOURCE).apply();
    }

    /** 供设置页连通自测使用：校验候选地址的 /api/health。 */
    public static boolean healthOk(String cand) {
        String v = norm(cand);
        if (v.isEmpty()) return false;
        try {
            String body = get(v + "/api/health", 1500, 2500);
            return body != null && body.contains("\"ok\":true");
        } catch (Exception ignored) { return false; }
    }

    /**
     * 确保 base() 指向可用的在线服务：
     * 1) 已保存地址（手动设置或上次局域网发现）健康检查通过 → 复用；
     * 2) UDP 广播发现同网段 server/app.py（端口 8766）→ 验证 /api/health → 保存；
     * 3) 内置云端地址 CLOUD_BASE → 验证 /api/health → 使用（无需电脑、无需 adb）；
     * 全部失败返回明确错误，由界面引导用户进入设置页配置服务地址。
     */
    public void ensureBase(final Cb<String> cb) {
        pool.execute(new Runnable() {
            @Override public void run() {
                try {
                    String saved = savedBase();
                    if (!saved.isEmpty() && healthOk(saved)) { postOk(cb, saved); return; }
                    // 旧地址（换网段 / 服务迁移 / 服务未启动）已失效：立即清除，
                    // 避免失败页继续显示打不开的旧地址，也让下次重试从干净的发现开始。
                    if (!saved.isEmpty()) clearBase();
                    String found = discoverSync();
                    if (found != null) {
                        setBase(found);
                        ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit().putString(KEY_SOURCE, "lan").apply();
                        postOk(cb, found);
                        return;
                    }
                    if (healthOk(CLOUD_BASE)) { postOk(cb, CLOUD_BASE); return; }
                    postFail(cb, "云端服务 " + CLOUD_BASE + " 不可达，且 UDP " + DISCOVERY_PORT
                            + " 无应答。请确认云服务器 shadowing-tv.service 已运行、TCP 8765 已放行，"
                            + "或在首页/设置页点「设置与诊断 → 服务地址与连接」配置服务地址");
                } catch (Exception e) { postFail(cb, msg(e)); }
            }
        });
    }

    /** 设置页连通自测：异步校验任意候选地址，回调均在主线程。 */
    public void checkBaseAsync(final String cand, final Cb<String> cb) {
        pool.execute(new Runnable() {
            @Override public void run() {
                String v = norm(cand);
                if (healthOk(v)) postOk(cb, v);
                else postFail(cb, "无法连接 " + v + "（/api/health 校验失败）");
            }
        });
    }

    /** 设置页主动扫描局域网服务（UDP 8766），成功后保存为 lan 来源。 */
    public void scanLanAsync(final Cb<String> cb) {
        pool.execute(new Runnable() {
            @Override public void run() {
                try {
                    String found = discoverSync();
                    if (found != null && healthOk(found)) {
                        setBase(found);
                        ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit().putString(KEY_SOURCE, "lan").apply();
                        postOk(cb, found);
                    } else postFail(cb, "局域网 UDP " + DISCOVERY_PORT + " 未发现可用的在线服务");
                } catch (Exception e) { postFail(cb, msg(e)); }
            }
        });
    }

    private String discoverSync() {
        DatagramSocket s = null;
        try {
            s = new DatagramSocket();
            s.setBroadcast(true);
            s.setSoTimeout(320);
            byte[] req = "PSTV_DISCOVER".getBytes(StandardCharsets.US_ASCII);
            LinkedHashSet<InetAddress> targets = new LinkedHashSet<InetAddress>();
            targets.add(InetAddress.getByName("255.255.255.255"));
            try {
                Enumeration<NetworkInterface> nis = NetworkInterface.getNetworkInterfaces();
                while (nis != null && nis.hasMoreElements()) {
                    NetworkInterface ni = nis.nextElement();
                    if (!ni.isUp() || ni.isLoopback() || ni.isVirtual()) continue;
                    Enumeration<InetAddress> addrs = ni.getInetAddresses();
                    while (addrs.hasMoreElements()) {
                        InetAddress ia = addrs.nextElement();
                        if (!(ia instanceof Inet4Address)) continue;
                        byte[] ip = ia.getAddress();
                        byte[] mask = netmaskOf(ni, ia);
                        if (mask == null) continue;
                        byte[] bc = new byte[4];
                        for (int i = 0; i < 4; i++) bc[i] = (byte) ((ip[i] & mask[i]) | (~mask[i] & 0xFF));
                        InetAddress bcast = InetAddress.getByAddress(bc);
                        if (!bcast.isAnyLocalAddress() && !bcast.equals(ia)) targets.add(bcast);
                    }
                }
            } catch (Exception ignored) { }
            LinkedHashSet<String> found = new LinkedHashSet<String>();
            for (int round = 0; round < 2; round++) {
                for (InetAddress t : targets) {
                    try { s.send(new DatagramPacket(req, req.length, t, DISCOVERY_PORT)); }
                    catch (Exception ignored) { }
                }
                long end = System.currentTimeMillis() + 1200;
                while (System.currentTimeMillis() < end) {
                    try {
                        byte[] buf = new byte[256];
                        DatagramPacket r = new DatagramPacket(buf, buf.length);
                        s.receive(r);
                        String m = new String(r.getData(), r.getOffset(), r.getLength(), StandardCharsets.UTF_8);
                        if (m.startsWith("PSTV_HERE|")) {
                            String[] p = m.split("\\|");
                            int port = 8765;
                            if (p.length > 2) { try { port = Integer.parseInt(p[2].trim()); } catch (Exception ignored) { } }
                            found.add("http://" + r.getAddress().getHostAddress() + ":" + port);
                        }
                    } catch (SocketTimeoutException ignored) { break; }
                    catch (Exception ignored) { }
                }
                if (!found.isEmpty()) break;
            }
            for (String cand : found) {
                if (healthOk(cand)) return cand;
            }
            return null;
        } catch (Exception ignored) {
            return null;
        } finally {
            if (s != null) s.close();
        }
    }

    private static byte[] netmaskOf(NetworkInterface ni, InetAddress addr) {
        try {
            for (java.net.InterfaceAddress ia : ni.getInterfaceAddresses()) {
                if (ia.getAddress() != null && ia.getAddress().equals(addr)) {
                    int len = ia.getNetworkPrefixLength();
                    if (len < 0 || len > 32) return null;
                    byte[] m = new byte[4];
                    for (int i = 0; i < 4; i++) {
                        int bits = Math.max(0, Math.min(8, len - i * 8));
                        m[i] = (byte) (0xFF << (8 - bits) & 0xFF);
                    }
                    return m;
                }
            }
        } catch (Exception ignored) { }
        return null;
    }

    public void shutdown() { pool.shutdownNow(); }

    // ---------------------------------------------------------------- 业务接口

    public void fetchCatalog(final Cb<Model.Corpus> cb) {
        pool.execute(new Runnable() {
            @Override public void run() {
                try {
                    String body = get(base() + "/api/catalog", 8000, 95000);
                    final Model.Corpus c = CorpusParser.parse(body);
                    postOk(cb, c);
                } catch (Exception e) { postFail(cb, msg(e)); }
            }
        });
    }

    public void fetchVideo(final String vid, final Cb<Model.Video> cb) {
        pool.execute(new Runnable() {
            @Override public void run() {
                try {
                    String body = get(base() + "/api/video/" + vid, 8000, 95000);
                    Model.Corpus c = CorpusParser.parse("{\"meta\":{},\"videos\":[" + body + "]}");
                    if (c.videos.isEmpty()) throw new IOException("empty video payload");
                    final Model.Video v = c.videos.get(0);
                    if (v.sections == null || v.sections.length == 0) throw new IOException("no sections");
                    postOk(cb, v);
                } catch (Exception e) { postFail(cb, msg(e)); }
            }
        });
    }

    public void fetchStream(final String vid, final Cb<StreamInfo> cb) {
        pool.execute(new Runnable() {
            @Override public void run() {
                try {
                    String body = get(base() + "/api/stream/" + vid, 5000, 40000);
                    Map<String, Object> m = Json.obj(Json.parse(body));
                    StreamInfo s = new StreamInfo();
                    s.url = Json.str(m, "url");
                    s.format = Json.str(m, "format");
                    s.resolveMs = Json.integer(m, "requestMs", Json.integer(m, "resolveMs", 0));
                    s.expiresInSec = Json.integer(m, "expiresInSec", 0);
                    s.cached = Json.bool(m, "cached");
                    s.proxy = Json.str(m, "proxy");
                    String src = Json.str(m, "source");
                    // 兼容旧服务端：不可用时返回 200 + available:false，这里统一转成 audio_unavailable 失败
                    if ((m != null && m.containsKey("available") && !Json.bool(m, "available"))
                            || "unavailable".equals(src) || "youtube_unreachable".equals(Json.str(m, "error"))) {
                        throw new IOException("audio_unavailable: 本课程暂未接入可播放音频源");
                    }
                    if (!s.proxy.isEmpty()) s.url = base() + s.proxy; // 经在线服务中继拉流：Range 透传，不落地文件
                    if (s.url.isEmpty()) throw new IOException("no stream url");
                    postOk(cb, s);
                } catch (Exception e) { postFail(cb, msg(e)); }
            }
        });
    }

    /** 服务与 LLM 配置状态（不携带任何 Key，Key 只保存在服务端环境变量）。 */
    public void fetchHealth(final Cb<Health> cb) {
        pool.execute(new Runnable() {
            @Override public void run() {
                try {
                    String body = get(base() + "/api/health", 4000, 8000);
                    Map<String, Object> m = Json.obj(Json.parse(body));
                    Health h = new Health();
                    h.ok = Json.bool(m, "ok");
                    h.version = Json.str(m, "version");
                    h.service = Json.str(m, "service");
                    Map<String, Object> llm = Json.obj(m == null ? null : m.get("llm"));
                    if (llm != null) {
                        h.llmConfigured = Json.bool(llm, "configured");
                        h.llmModel = Json.str(llm, "model");
                        h.llmHost = Json.str(llm, "endpointHost");
                        h.llmNote = Json.str(llm, "note");
                    }
                    postOk(cb, h);
                } catch (Exception e) { postFail(cb, msg(e)); }
            }
        });
    }

    /**
     * LLM 解析代理：POST /api/ai {kind:"word"|"sent", prompt}。
     * 失败（503 llm_not_configured / 502 llm_upstream_error 等）走 cb.fail(err)，由界面回退本地模板。
     */
    public void fetchAi(final String kind, final String prompt, final Cb<AiResp> cb) {
        pool.execute(new Runnable() {
            @Override public void run() {
                try {
                    String req = "{\"kind\":\"" + jesc(kind == null ? "sent" : kind) + "\",\"prompt\":\"" + jesc(prompt == null ? "" : prompt) + "\"}";
                    String body = request(base() + "/api/ai", "POST", req, 4000, 32000);
                    Map<String, Object> m = Json.obj(Json.parse(body));
                    if (m == null || !Json.bool(m, "ok")) throw new IOException("ai: " + Json.str(m, "error"));
                    AiResp r = new AiResp();
                    r.text = Json.str(m, "text");
                    r.model = Json.str(m, "model");
                    r.source = Json.str(m, "source", "llm");
                    r.ms = Json.integer(m, "ms", 0);
                    r.chars = Json.integer(m, "llmChars", r.text.length());
                    if (r.text == null || r.text.trim().isEmpty()) throw new IOException("ai: empty text");
                    postOk(cb, r);
                } catch (Exception e) { postFail(cb, msg(e)); }
            }
        });
    }

    // ---------------------------------------------------------------- 跨端 SRS（FSRS-6）

    /** 与 Mac SrsCard 字段对齐的同步卡片（updatedAt 为 epoch 秒，dueDay 为本地日序号）。 */
    public static final class SrsItem {
        public String id = "";
        public String kind = "phrase";
        public String front = "";
        public String back = "";
        public String ipa = "";
        public String note = "";
        public String sourceSentence = "";
        public String sourceZh = "";
        public String vid = "";
        public String courseTitle = "";
        public int sec, si, startMs, endMs;
        public double stability, difficulty = 5, updatedAt;
        public int dueDay, reps, lapses, lastReviewDay, createdDay;
        public String originDevice = "";

        static SrsItem fromMap(Map<String, Object> m) {
            if (m == null) return null;
            String front = Json.str(m, "front", "");
            if (front.trim().isEmpty() || Json.bool(m, "deleted")) return null;
            SrsItem it = new SrsItem();
            it.id = Json.str(m, "id", "");
            it.kind = Json.str(m, "kind", "phrase");
            it.front = front;
            it.back = Json.str(m, "back", "");
            it.ipa = Json.str(m, "ipa", "");
            it.note = Json.str(m, "note", "");
            it.sourceSentence = Json.str(m, "sourceSentence", "");
            it.sourceZh = Json.str(m, "sourceZh", "");
            it.vid = Json.str(m, "vid", "");
            it.courseTitle = Json.str(m, "courseTitle", "");
            it.sec = Json.integer(m, "sec", 0);
            it.si = Json.integer(m, "si", 0);
            it.startMs = Json.integer(m, "startMs", 0);
            it.endMs = Json.integer(m, "endMs", 0);
            it.stability = Json.dbl(m, "stability", 0);
            it.difficulty = Json.dbl(m, "difficulty", 5);
            it.updatedAt = Json.dbl(m, "updatedAt", 0);
            it.dueDay = Json.integer(m, "dueDay", 0);
            it.reps = Json.integer(m, "reps", 0);
            it.lapses = Json.integer(m, "lapses", 0);
            it.lastReviewDay = Json.integer(m, "lastReviewDay", 0);
            it.createdDay = Json.integer(m, "createdDay", 0);
            it.originDevice = Json.str(m, "originDevice", "");
            return it.id.isEmpty() ? null : it;
        }

        private String cardJson() {
            // 用 Map 转 JSON 时手写键值，避免引入额外序列化依赖
            StringBuilder b = new StringBuilder(256);
            b.append('{');
            appendJsonField(b, "id", id); b.append(',');
            appendJsonField(b, "kind", kind); b.append(',');
            appendJsonField(b, "front", front); b.append(',');
            appendJsonField(b, "back", back); b.append(',');
            appendJsonField(b, "ipa", ipa); b.append(',');
            appendJsonField(b, "note", note); b.append(',');
            appendJsonField(b, "sourceSentence", sourceSentence); b.append(',');
            appendJsonField(b, "sourceZh", sourceZh); b.append(',');
            b.append("\"contextBefore\":\"\",\"contextAfter\":\"\",");
            appendJsonField(b, "vid", vid); b.append(',');
            appendJsonField(b, "courseTitle", courseTitle); b.append(',');
            b.append("\"sec\":").append(sec).append(",\"si\":").append(si)
             .append(",\"startMs\":").append(startMs).append(",\"endMs\":").append(endMs)
             .append(",\"stability\":").append(stability).append(",\"difficulty\":").append(difficulty)
             .append(",\"dueDay\":").append(dueDay).append(",\"reps\":").append(reps)
             .append(",\"lapses\":").append(lapses).append(",\"lastReviewDay\":").append(lastReviewDay)
             .append(",\"createdDay\":").append(createdDay).append(",\"updatedAt\":").append(updatedAt).append(',');
            appendJsonField(b, "originDevice", originDevice);
            b.append('}');
            return b.toString();
        }
    }

    private static void appendJsonField(StringBuilder b, String k, String v) {
        b.append('"').append(k).append("\":\"").append(jesc(v)).append('"');
    }

    private static List<SrsItem> parseSrsList(Object raw) {
        List<SrsItem> out = new ArrayList<>();
        List<Object> arr = Json.arr(raw);
        if (arr != null) {
            for (Object o : arr) {
                SrsItem it = SrsItem.fromMap(Json.obj(o));
                if (it != null) out.add(it);
            }
        }
        return out;
    }

    /** GET /api/srs：拉取服务端合并后的全部有效卡片。 */
    public void fetchSrs(final Cb<List<SrsItem>> cb) {
        pool.execute(new Runnable() {
            @Override public void run() {
                try {
                    String body = get(base() + "/api/srs", 5000, 15000);
                    Map<String, Object> m = Json.obj(Json.parse(body));
                    if (m == null || !Json.bool(m, "ok")) throw new IOException("srs: bad response");
                    postOk(cb, parseSrsList(m.get("items")));
                } catch (Exception e) { postFail(cb, msg(e)); }
            }
        });
    }

    /** POST /api/srs/rate：服务端按 FSRS-6 打分并持久化，返回更新后的卡片。 */
    public void rateSrs(final SrsItem item, final int rating, final Cb<SrsItem> cb) {
        pool.execute(new Runnable() {
            @Override public void run() {
                try {
                    String req = "{\"id\":\"" + jesc(item.id) + "\",\"rating\":" + rating
                            + ",\"originDevice\":\"tv\",\"card\":" + item.cardJson() + "}";
                    String body = request(base() + "/api/srs/rate", "POST", req, 5000, 15000);
                    Map<String, Object> m = Json.obj(Json.parse(body));
                    SrsItem updated = m == null ? null : SrsItem.fromMap(Json.obj(m.get("item")));
                    if (updated == null || !Json.bool(m, "ok")) throw new IOException("srs rate failed");
                    postOk(cb, updated);
                } catch (Exception e) { postFail(cb, msg(e)); }
            }
        });
    }

    // ---------------------------------------------------------------- HTTP

    private static String jesc(String s) {
        if (s == null) return "";
        StringBuilder b = new StringBuilder(s.length() + 16);
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '"': b.append("\\\""); break;
                case '\\': b.append("\\\\"); break;
                case '\n': b.append("\\n"); break;
                case '\r': b.append("\\r"); break;
                case '\t': b.append("\\t"); break;
                default:
                    if (c < 0x20) b.append(String.format("\\u%04x", (int) c)); else b.append(c);
            }
        }
        return b.toString();
    }

    /** 判断取流/播放错误是否为「课程无音频源」（502 audio_unavailable 或旧版 youtube_unreachable）。 */
    public static boolean isAudioUnavailable(String err) {
        return err != null && (err.contains("audio_unavailable") || err.contains("youtube_unreachable"));
    }

    /** 把 502 / MediaPlayer 原始报错转成电视端可读的中文提示；非无源错误返回原文。 */
    public static String friendlyStreamErr(String err, boolean audioPlayable) {
        if (isAudioUnavailable(err) || !audioPlayable) {
            return "本课程暂无可用音频源（云服务器无法访问 YouTube，且未映射哔哩哔哩音频）";
        }
        return err == null || err.trim().isEmpty() ? "在线音频流加载失败" : err;
    }

    private static String msg(Exception e) {
        String s = e.getMessage();
        if (s == null) s = e.getClass().getSimpleName();
        return s.length() > 160 ? s.substring(0, 160) : s;
    }

    private <T> void postOk(final Cb<T> cb, final T v) {
        main.post(new Runnable() { @Override public void run() { cb.ok(v); } });
    }

    private <T> void postFail(final Cb<T> cb, final String err) {
        main.post(new Runnable() { @Override public void run() { cb.fail(err); } });
    }

    private static String get(String url, int connectMs, int readMs) throws IOException {
        return request(url, "GET", null, connectMs, readMs);
    }

    private static String request(String url, String method, String jsonBody, int connectMs, int readMs) throws IOException {
        if (url == null || url.startsWith("/")) throw new IOException("服务地址未确定，正在自动发现局域网服务");
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(connectMs);
        c.setReadTimeout(readMs);
        c.setUseCaches(false);
        c.setRequestProperty("Accept", "application/json");
        if (jsonBody != null) {
            c.setRequestMethod("POST");
            c.setDoOutput(true);
            c.setRequestProperty("Content-Type", "application/json; charset=utf-8");
            byte[] out = jsonBody.getBytes(StandardCharsets.UTF_8);
            c.setFixedLengthStreamingMode(out.length);
            java.io.OutputStream os = c.getOutputStream();
            try {
                os.write(out);
                os.flush();
            } finally {
                os.close();
            }
        }
        try {
            int code = c.getResponseCode();
            InputStream in = code >= 400 ? c.getErrorStream() : c.getInputStream();
            String body = in == null ? "" : readAll(in);
            if (code >= 400) {
                String detail = "";
                try {
                    Map<String, Object> m = Json.obj(Json.parse(body));
                    detail = Json.str(m, "error") + " " + Json.str(m, "detail");
                } catch (RuntimeException ignored) { }
                throw new IOException("HTTP " + code + " " + detail.trim());
            }
            return body;
        } finally {
            c.disconnect();
        }
    }

    private static String readAll(InputStream in) throws IOException {
        try {
            ByteArrayOutputStream bo = new ByteArrayOutputStream(65536);
            byte[] buf = new byte[16384];
            int n;
            while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
            return new String(bo.toByteArray(), StandardCharsets.UTF_8);
        } finally {
            in.close();
        }
    }
}
