package com.fubao.shadow.data;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.LruCache;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.util.Collections;
import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * 在线封面加载器：只做内存缓存，不写本地文件；不可用时调用方绘制渐变占位封面。
 * v1.4.1 健壮性修正：
 * - pending / failed 改为跨线程安全集合（原先裸 HashSet 在工作线程与主线程并发读写，存在竞态）；
 * - 失败不再永久拉黑：60s 冷却后允许重试（网络恢复 / 电视重连 Wi-Fi 后可自愈）；
 * - 国内网络访问 i.ytimg.com 不通时做 10 分钟会话级熔断：避免为数百门课串行排队发起注定失败的海外连接
 *   （原先每张封面最坏串行尝试 4 个 URL，单张最坏阻塞工作线程约 28 秒），直接秒开本地渐变占位封面。
 */
public final class ThumbLoader {
    private static final long FAIL_COOLDOWN_MS = 60_000L;
    private static final long YT_BLOCK_MS = 10 * 60_000L;

    private final LruCache<String, Bitmap> cache = new LruCache<String, Bitmap>(24 * 1024 * 1024) {
        @Override protected int sizeOf(String k, Bitmap v) { return v.getByteCount(); }
    };
    private final Set<String> pending = Collections.newSetFromMap(new ConcurrentHashMap<String, Boolean>());
    private final java.util.concurrent.ConcurrentHashMap<String, Long> failedAt = new java.util.concurrent.ConcurrentHashMap<String, Long>();
    private final ExecutorService pool = Executors.newFixedThreadPool(2);
    private final Handler main = new Handler(Looper.getMainLooper());
    private volatile long ytBlockedUntil = 0L;

    public Bitmap get(final String vid, final String url, final Runnable onLoaded) {
        Bitmap b = cache.get(vid);
        if (b != null) return b;
        if (url == null || url.isEmpty()) return null;
        long now = SystemClock.uptimeMillis();
        if (url.contains("ytimg.com") && now < ytBlockedUntil) return null;
        Long fAt = failedAt.get(vid);
        if (fAt != null) {
            if (now - fAt.longValue() < FAIL_COOLDOWN_MS) return null;
            failedAt.remove(vid);
        }
        if (!pending.add(vid)) return null;
        pool.execute(new Runnable() {
            @Override public void run() {
                Bitmap bm = null;
                boolean netTimeout = false;
                try {
                    bm = fetch(url);
                } catch (SocketTimeoutException ste) {
                    netTimeout = true;
                } catch (java.net.ConnectException ce) {
                    netTimeout = true;
                } catch (java.net.UnknownHostException uhe) {
                    netTimeout = true;
                } catch (Exception ignored) { }
                pending.remove(vid);
                if (bm != null) {
                    cache.put(vid, bm);
                    failedAt.remove(vid);
                    if (onLoaded != null) main.post(onLoaded);
                } else {
                    failedAt.put(vid, SystemClock.uptimeMillis());
                    if (netTimeout && url.contains("ytimg.com")) {
                        ytBlockedUntil = SystemClock.uptimeMillis() + YT_BLOCK_MS;
                    }
                }
            }
        });
        return null;
    }

    public boolean failed(String vid) {
        Long fAt = failedAt.get(vid);
        return fAt != null && SystemClock.uptimeMillis() - fAt.longValue() < FAIL_COOLDOWN_MS;
    }

    public void shutdown() { pool.shutdownNow(); }

    private static Bitmap fetch(String url) throws Exception {
        // 高清 16:9 优先：maxresdefault → hq720 → 原地址 → mqdefault
        java.util.List<String> candidates = new java.util.ArrayList<String>(4);
        java.util.regex.Matcher m = java.util.regex.Pattern.compile("/vi/([A-Za-z0-9_-]+)/").matcher(url == null ? "" : url);
        if (m.find()) {
            String id = m.group(1);
            candidates.add("https://i.ytimg.com/vi/" + id + "/maxresdefault.jpg");
            candidates.add("https://i.ytimg.com/vi/" + id + "/hq720.jpg");
            if (url != null && !url.isEmpty()) candidates.add(url);
            candidates.add("https://i.ytimg.com/vi/" + id + "/mqdefault.jpg");
        } else if (url != null && !url.isEmpty()) {
            candidates.add(url);
        }
        Exception last = null;
        for (String u : candidates) {
            try {
                Bitmap bm = fetchOne(u);
                if (bm != null) return bm;
            } catch (SocketTimeoutException ste) {
                throw ste; // 连接超时/不可达不逐个重试 4 个 URL，直接上抛触发熔断
            } catch (java.net.ConnectException ce) {
                throw ce;
            } catch (java.net.UnknownHostException uhe) {
                throw uhe;
            } catch (Exception e) { last = e; }
        }
        if (last != null) throw last;
        throw new IllegalStateException("thumbnail unavailable");
    }

    private static Bitmap fetchOne(String url) throws Exception {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(2500);
        c.setReadTimeout(4000);
        c.setInstanceFollowRedirects(true);
        c.setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36");
        try {
            if (c.getResponseCode() != 200) throw new IllegalStateException("HTTP " + c.getResponseCode());
            InputStream in = c.getInputStream();
            ByteArrayOutputStream bo = new ByteArrayOutputStream(32768);
            byte[] buf = new byte[16384];
            int n;
            try {
                while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
            } finally { in.close(); }
            byte[] data = bo.toByteArray();
            BitmapFactory.Options o = new BitmapFactory.Options();
            o.inJustDecodeBounds = true;
            BitmapFactory.decodeByteArray(data, 0, data.length, o);
            // 目标宽度约 640px（卡片 407px 显示足够清晰），RGB_565 降低内存占用
            int sample = 1;
            while (o.outWidth / (sample * 2) >= 640) sample *= 2;
            BitmapFactory.Options o2 = new BitmapFactory.Options();
            o2.inSampleSize = sample;
            o2.inPreferredConfig = Bitmap.Config.RGB_565;
            return BitmapFactory.decodeByteArray(data, 0, data.length, o2);
        } finally {
            c.disconnect();
        }
    }
}
