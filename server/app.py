#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""鹦鹉跟读 TV · 在线数据与取流服务（C 在线形态的服务端）。

职责（客户端不携带任何语料 / 音频本地文件，全部在运行时向本服务请求）：
  GET /api/health           服务与在线抓取进度
  GET /api/catalog          在线语料册：32 个真实 YouTube 视频（14 频道 / 14 主题）的元数据 + 小节摘要（不含句子正文）
  GET /api/video/<videoId>  单个视频的全文：小节 → 句子 → 词级时间轴 / 音变 / 语块
  GET /api/stream/<videoId> 在线取流：触发服务端内存缓冲拉流（yt-dlp 管道），返回播放代理地址
  GET /api/audio/<videoId>  音频流代理（支持 Range）：服务端把内存缓冲的音频按字节区间发给电视，不落地文件
  POST /api/ai              LLM 解析代理（配置服务端 LLM_BASE_URL / LLM_API_KEY 后启用；Key 不下发客户端、不写日志）

数据抓取复用 tools/fetch_youtube_corpus.py（yt-dlp 抓人工 CC + 自动字幕，按词对齐时间轴并切小节）。
启动后在后台线程向 YouTube 在线抓取；字幕缓存仅存在于服务端（--cache），客户端不做本地持久化。
"""
import argparse
import importlib.util
import json
import os
import re
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
TV_ROOT = os.path.dirname(HERE)
if HERE not in sys.path:
    sys.path.insert(0, HERE)
import bili_seed
import material_studio
for _cand_fpy in (os.path.join(HERE, 'tools', 'fetch_youtube_corpus.py'),
                  os.path.join(HERE, 'fetch_youtube_corpus.py'),
                  os.path.join(TV_ROOT, 'tools', 'fetch_youtube_corpus.py')):
    if os.path.exists(_cand_fpy):
        FETCH_PY = _cand_fpy
        break
else:
    FETCH_PY = os.path.join(TV_ROOT, 'tools', 'fetch_youtube_corpus.py')
if HERE not in sys.path:
    sys.path.insert(0, HERE)

_spec = importlib.util.spec_from_file_location('fetch_youtube_corpus', FETCH_PY)
F = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(F)

SERVER_VERSION = '1.6.0'
TZ_CN = timezone(timedelta(hours=8))

# LLM 代理配置（Mac 本机模式持久化在私有目录 llm_config.json 0600；电视端仍走环境变量）
LLM = {
    'base': os.environ.get('LLM_BASE_URL', '').strip().rstrip('/'),
    'key': os.environ.get('LLM_API_KEY', '').strip(),
    'model': (os.environ.get('LLM_MODEL', '').strip() or 'gpt-4o-mini'),
}


def is_local_base(base):
    try:
        h = (urllib.parse.urlparse(base or '').hostname or '').lower()
        return h in ('127.0.0.1', 'localhost', '::1')
    except Exception:
        return False


def llm_ready():
    return bool(LLM.get('base')) and (bool(LLM.get('key')) or is_local_base(LLM['base']))


def _llm_config_path():
    return os.path.join(LOCAL_DATA_DIR or '/tmp', 'llm_config.json')


def load_llm_config():
    p = _llm_config_path()
    if not os.path.isfile(p):
        return False
    try:
        with open(p, 'r', encoding='utf-8') as f:
            obj = json.load(f)
        LLM['base'] = str(obj.get('base') or '').strip().rstrip('/')
        LLM['key'] = str(obj.get('key') or '').strip()
        LLM['model'] = str(obj.get('model') or '').strip() or 'gpt-4o-mini'
        return True
    except Exception as e:  # noqa
        log('[llm] 读取本地 LLM 配置失败：', e)
        return False


def save_llm_config():
    p = _llm_config_path()
    os.makedirs(os.path.dirname(p), exist_ok=True)
    tmp = p + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        json.dump({'base': LLM['base'], 'key': LLM['key'], 'model': LLM['model']}, f, ensure_ascii=False, indent=2)
    os.chmod(tmp, 0o600)
    os.replace(tmp, p)
    os.chmod(p, 0o600)


def llm_status():
    """健康检查里暴露的 LLM 状态：只给是否配置 / 模型 / 上游主机 / Key 掩码，不含 Key 明文。"""
    base = LLM.get('base', '')
    host = urllib.parse.urlparse(base).netloc if base else ''
    key = LLM.get('key') or ''
    return {
        'configured': llm_ready(),
        'model': LLM.get('model', ''),
        'base': base,
        'hasKey': bool(key),
        'keyMask': ((key[:4] + '*' * max(4, len(key) - 8) + key[-4:]) if len(key) >= 10 else ('*' * len(key) if key else '')),
        'endpointHost': host,
        'isLocal': is_local_base(base),
        'note': '支持 Ollama（本机免 Key）与 DeepSeek 等 OpenAI 兼容接口；Key 仅存服务端私有文件（0600），不写日志',
    }


SYSTEM_PROMPT = ('你是鹦鹉跟读的英语讲解助手。请用简体中文、口语化、清晰实用；严格按用户要求的分点数分点回答，'
                 '每点以 ①②③… 开头；不评分、不排名、不编造词源。')

DEEP_SYSTEM_PROMPT = (
    '你是资深英语发音与语法教练，面向跟读训练讲解英文句子。请用简体中文，按固定三大板块输出，每板块下用 ①②③… 列 2~5 个精炼要点：\n'
    '【语法结构】拆解句子主干（主谓宾/从句/非谓语/时态语态），点出核心搭配与可替换句型；\n'
    '【连读与弱读】具体标出连读（辅音+元音、连读省音）、弱读（虚词如 a/of/to/and/that 弱读为 /ə/ 等）、失去爆破（词尾爆破音不释放，如 /t/ /k/ /d/）与同化现象，并给出近似发音提示（用中文谐音或 IPA 适度辅助）；\n'
    '【吞音与未发音词】指出字幕里写出来但口语中常被弱读吞掉、几乎听不见的词或音节（如 h 字母不发音、and→/n/、have→/əv/、of→/ə/、词尾 -ed/-s 轻音、功能词整体弱化），说明听到什么声音对应哪个词，帮助学习者对齐耳朵与文本。\n'
    '只针对用户给出的这一句，不要泛泛而谈。'
)


def llm_complete(prompt, kind, timeout=60, max_tokens=1600, system_prompt=None):
    """调用 OpenAI 兼容的 /chat/completions；本机 Ollama 免 Key 且强制绕过代理。返回 (text, ms, model, usage)。"""
    cfg = LLM
    url = cfg['base'].rstrip('/') + '/chat/completions'
    is_local = is_local_base(cfg['base'])
    sys_p = system_prompt or (DEEP_SYSTEM_PROMPT if kind == 'deep' else SYSTEM_PROMPT)
    payload = {
        'model': cfg['model'],
        'messages': [
            {'role': 'system', 'content': sys_p},
            {'role': 'user', 'content': prompt},
        ],
        'temperature': 0.3 if kind == 'deep' else 0.4,
        'max_tokens': max_tokens,
    }
    if is_local or 'ollama' in (cfg['base'] or '').lower():
        payload['think'] = False
    data = json.dumps(payload, ensure_ascii=False).encode('utf-8')
    headers = {'Content-Type': 'application/json', 'Accept': 'application/json'}
    if cfg.get('key'):
        headers['Authorization'] = 'Bearer ' + cfg['key']
    req = urllib.request.Request(url, data=data, method='POST', headers=headers)
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({})) if is_local else urllib.request.build_opener()
    t0 = time.time()
    with opener.open(req, timeout=timeout) as r:
        raw = r.read().decode('utf-8', 'replace')
    ms = int((time.time() - t0) * 1000)
    try:
        obj = json.loads(raw)
    except Exception:
        raise RuntimeError('upstream returned non-JSON')
    if isinstance(obj, dict) and obj.get('error'):
        raise RuntimeError('upstream error: ' + str(obj.get('error'))[:160])
    try:
        text = obj['choices'][0]['message']['content']
    except Exception:
        raise RuntimeError('upstream response missing choices[0].message.content')
    if not isinstance(text, str):
        text = str(text)
    # 剥离 qwen3 偶发 think 标签残留
    text = re.sub(r'<think>[\s\S]*?</think>', '', text).strip()
    model = obj.get('model', cfg['model']) if isinstance(obj, dict) else cfg['model']
    usage = obj.get('usage') if isinstance(obj, dict) else None
    return text.strip(), ms, str(model), usage if isinstance(usage, dict) else {}

VIDEO_IDS = list(F.DEFAULT_VIDEOS)

STATE = {
    'ready': threading.Event(),
    'cache': '/tmp/shadowing_online_cache',
    'videos': {},          # id -> full video dict
    'errors': {},          # id -> error text
    'building': True,
    'started_at': time.time(),
    'stream_cache': {},    # vid -> {url, mime, expiresAt, resolvedAt, resolveMs, format}
}


def log(*a):
    print(time.strftime('[%H:%M:%S]'), *a, flush=True)


def lan_ips():
    """返回本机局域网 IPv4（供健康检查与手动配置服务地址时参考）。"""
    import socket
    out = []
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(('8.8.8.8', 80))
        ip = s.getsockname()[0]
        s.close()
        if ip and not ip.startswith('127.') and not ip.startswith('198.18.'):
            out.append(ip)
    except Exception:
        pass
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if ip and not ip.startswith('127.') and not ip.startswith('198.18.') and ip not in out:
                out.append(ip)
    except Exception:
        pass
    return out


def _pick_data_path(fname, env_name):
    cand_env = os.environ.get(env_name, '').strip()
    if cand_env:
        return cand_env
    in_data = os.path.join(HERE, 'data', fname)
    if os.path.exists(in_data):
        return in_data
    flat = os.path.join(HERE, fname)
    if os.path.exists(flat):
        return flat
    return os.path.join(TV_ROOT, 'data', fname)


CORPUS_JSON = _pick_data_path('youtube_corpus.json', 'CORPUS_JSON')

# 本机独立模式（--local-mac）专用状态：默认关闭，Android 电视服务端完全不受影响
LOCAL_MAC = False
LOCAL_DATA_DIR = ''


def soe_config_dir():
    """腾讯云 SOE 密钥只保存在服务端（默认 /var/lib/shadowing_tv/soe_config.json，0600）。"""
    return os.environ.get('SHADOW_SOE_CONFIG_DIR', '/var/lib/shadowing_tv')
LOCAL_MEDIA = {}       # vid -> 本机磁盘音频绝对路径
CUSTOM_IDS = []        # 自定义导入课程 id（新的在前）
_CORPUS_FALLBACK = None


def corpus_fallback(vid):
    """仅自动字幕（无人工 CC）课程的兜底：取 sync_parroto_corpus.py 已装配好的同流水线语料。"""
    global _CORPUS_FALLBACK
    if _CORPUS_FALLBACK is None:
        try:
            with open(CORPUS_JSON, 'r', encoding='utf-8') as f:
                _CORPUS_FALLBACK = {v['id']: v for v in json.load(f)['videos']}
        except Exception as e:  # noqa
            log('预装配语料兜底不可用：', e)
            _CORPUS_FALLBACK = {}
    return _CORPUS_FALLBACK.get(vid)


def load_prebuilt_corpus():
    """v1.4.0+：直接加载 data/youtube_corpus.json（764 门已装配语料），秒级就绪，
    不依赖 /tmp 字幕缓存，也不必启动时向 YouTube 重抓全部字幕；音频仍在播放时按需在线取流。
    """
    try:
        with open(CORPUS_JSON, 'r', encoding='utf-8') as f:
            data = json.load(f)
        videos = {v['id']: v for v in data.get('videos', []) if v.get('id') in VIDEO_IDS}
        if len(videos) < len(VIDEO_IDS) * 0.9:
            return False
        STATE['videos'] = videos
        STATE['errors'].clear()
        STATE['corpusMode'] = 'prebuilt'
        STATE['building'] = False
        STATE['ready'].set()
        if LOCAL_MAC:
            load_local_custom_courses()
        material_studio.load_course_overrides(sys.modules[__name__])
        log('预装配语料已加载：%d / %d（免字幕缓存，音频按需在线解析）' % (len(videos), len(VIDEO_IDS)))
        return True
    except Exception as e:  # noqa
        log('预装配语料加载失败：', e)
        if LOCAL_MAC:
            load_local_custom_courses()
            STATE['building'] = False
            STATE['ready'].set()
            return True
        return False


# ---------------------------------------------------------------- 哔哩哔哩音频源
# 国内云服务器通常无法访问 YouTube，但可直连 B 站 playurl API 与音频 CDN。
# TED / TEDx / TED-Ed 等在 B 站有同内容搬运，音频与本地逐词字幕时间轴一致，
# 由 data/bili_audio_map.json 提供 YouTube ID → (bvid, cid) 映射；
# 服务端运行时仅需调用 playurl 取签名音频直链并按 Range 透传，无需 yt-dlp、无全量内存缓冲。

BILI_MAP_JSON = _pick_data_path('bili_audio_map.json', 'BILI_MAP_JSON')
BILI_SEED_JSON = _pick_data_path('bili_catalog_seed.json', 'BILI_SEED_JSON')
BILI_DISABLED = os.environ.get('BILI_DISABLED', '').strip().lower() in ('1', 'true', 'yes')
BILI_API = 'https://api.bilibili.com/x/player/playurl'
BILI_UA = ('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
           '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36')
BILI_REFERER = 'https://www.bilibili.com/'
BILI_MAP = {}
BILI_URLS = {}
BILI_LOCK = threading.Lock()
BILI_STATS = {'playurlOk': 0, 'playurlFail': 0, 'lastMapRefreshAt': '', 'lastProbeAt': '', 'lastAudioError': ''}
YOUTUBE_REACHABLE = True
YOUTUBE_CHECK_AT = 0.0


def check_youtube(force=False):
    """轻量探测 YouTube 出站可达性，避免在国内服务器上对未映射课程长时间等待 yt-dlp 重试。"""
    global YOUTUBE_REACHABLE, YOUTUBE_CHECK_AT
    import urllib.request
    now = time.time()
    if not force and now - YOUTUBE_CHECK_AT < 300:
        return YOUTUBE_REACHABLE
    YOUTUBE_CHECK_AT = now
    try:
        req = urllib.request.Request('https://www.youtube.com/', headers={'User-Agent': BILI_UA})
        with urllib.request.urlopen(req, timeout=4) as r:
            YOUTUBE_REACHABLE = r.status < 500
    except Exception:  # noqa
        YOUTUBE_REACHABLE = False
    log('YouTube 出站探测：%s' % ('可达' if YOUTUBE_REACHABLE else '不可达（未映射课程将快速返回明确错误）'))
    return YOUTUBE_REACHABLE


def load_bili_map():
    """载入 B 站音频映射；文件不存在或 BILI_DISABLED=1 时静默保持 YouTube 模式。"""
    if BILI_DISABLED:
        return
    try:
        if os.path.exists(BILI_MAP_JSON):
            with open(BILI_MAP_JSON, 'r', encoding='utf-8') as f:
                data = json.load(f)
            if isinstance(data, dict):
                BILI_MAP.clear()
                BILI_MAP.update({k: v for k, v in data.items()
                                 if isinstance(v, dict) and v.get('bvid') and v.get('cid')})
                log('哔哩哔哩音频映射已加载：%d 门（优先走 B 站音频代理）' % len(BILI_MAP))
    except Exception as e:  # noqa
        log('哔哩哔哩音频映射加载失败：', e)


def bili_audio_url(bvid, cid, refresh=False):
    """解析 B 站 DASH 音频直链，内存缓存并在到期前自动刷新。"""
    import urllib.request
    key = '%s|%s' % (bvid, cid)
    now = time.time()
    with BILI_LOCK:
        cached = BILI_URLS.get(key)
    if not refresh and cached and cached['expires'] - 90 > now:
        return cached
    url = (BILI_API + '?bvid=' + urllib.parse.quote(str(bvid))
           + '&cid=' + urllib.parse.quote(str(cid)) + '&qn=16&fnval=16&fourk=0')
    req = urllib.request.Request(url, headers={'User-Agent': BILI_UA, 'Referer': BILI_REFERER})
    try:
        with urllib.request.urlopen(req, timeout=12) as r:
            d = json.loads(r.read().decode('utf-8', 'replace'))
        if d.get('code') != 0:
            raise RuntimeError('bili playurl code=%s' % d.get('code'))
        BILI_STATS['playurlOk'] += 1
    except Exception as e:
        BILI_STATS['playurlFail'] += 1
        BILI_STATS['lastAudioError'] = str(e)[:120]
        raise
    data = d.get('data') or {}
    dash = (data.get('dash') or {}).get('audio') or []
    chosen = None
    for a in dash:
        u = a.get('baseUrl') or a.get('base_url')
        if u and ('audio/mp4' in (a.get('mimeType') or '') or '.m4s' in u):
            chosen = (u, a.get('mimeType') or 'audio/mp4')
            break
    if not chosen and dash:
        for a in dash:
            u = a.get('baseUrl') or a.get('base_url')
            if u:
                chosen = (u, a.get('mimeType') or 'audio/mp4')
                break
    if not chosen:
        for a in data.get('durl') or []:
            if a.get('url'):
                chosen = (a['url'], 'audio/mp4')
                break
    if not chosen:
        raise RuntimeError('bili no audio stream')
    expires = int(now + 1800)
    try:
        q = urllib.parse.parse_qs(urllib.parse.urlparse(chosen[0]).query)
        if q.get('deadline'):
            expires = min(expires, int(q['deadline'][0]) - 60)
    except Exception:  # noqa
        pass
    cached = {'url': chosen[0], 'mime': chosen[1], 'expires': expires}
    with BILI_LOCK:
        BILI_URLS[key] = cached
    return cached


def refresh_bili_from_seed(quiet=False):
    """基于随包静态种子自动补录高置信映射；仅读本地文件与 playurl，不触碰 B 站 WAF。"""
    if BILI_DISABLED:
        return 0
    try:
        added = bili_seed.auto_fill(
            os.path.join(TV_ROOT, 'data', 'youtube_corpus.json'),
            BILI_SEED_JSON, BILI_MAP_JSON, BILI_MAP)
        if added:
            BILI_MAP.update(added)
            with BILI_LOCK:
                for v in added.values():
                    BILI_URLS.pop('%s|%s' % (v['bvid'], v['cid']), None)
            BILI_STATS['lastMapRefreshAt'] = datetime.now(TZ_CN).isoformat(timespec='seconds')
            log('静态种子自动补录：+%d 门（总计 %d 门）' % (len(added), len(BILI_MAP)))
        elif not quiet:
            log('静态种子巡检：暂无新增高置信映射（当前 %d 门）' % len(BILI_MAP))
        return len(added)
    except Exception as e:  # noqa
        log('静态种子补录失败：', e)
        return 0


def bili_maintain_loop():
    """每 6 小时：种子补录 + 抽样 playurl 探活，保障长期运行无需外部开发机。"""
    while True:
        time.sleep(6 * 3600)
        try:
            refresh_bili_from_seed()
            items = list(BILI_MAP.items())[:24]
            ok = 0
            for vid, m in items:
                try:
                    bili_audio_url(m['bvid'], m['cid'], refresh=True)
                    ok += 1
                except Exception:
                    pass
                time.sleep(0.2)
            BILI_STATS['lastProbeAt'] = datetime.now(TZ_CN).isoformat(timespec='seconds')
            log('B 站音频巡检：playurl 抽样 %d/%d 可用，映射 %d 门' % (ok, len(items), len(BILI_MAP)))
        except Exception as e:  # noqa
            log('B 站音频巡检异常：', e)


load_bili_map()
refresh_bili_from_seed(quiet=True)
threading.Thread(target=bili_maintain_loop, name='bili-maintain', daemon=True).start()


def _reload_bili_map(signum=None, frame=None):
    """SIGHUP 热重载音频映射：更新映射无需重启服务、不中断正在播放的音频流。"""
    try:
        with BILI_LOCK:
            BILI_URLS.clear()
        load_bili_map()
        refresh_bili_from_seed()
        log('收到 SIGHUP：已热重载哔哩哔哩音频映射（%d 门）' % len(BILI_MAP))
    except Exception as e:  # noqa
        log('SIGHUP 热重载映射失败：', e)


# ---------------------------------------------------------------- 局域网服务发现

DISCOVERY_PORT = 8766
DISCOVERY_MAGIC = b'PSTV_DISCOVER'

def start_discovery(port=DISCOVERY_PORT, http_port=8765):
    """UDP 广播应答：电视端在不知道电脑 IP 时发 PSTV_DISCOVER，本服务回 PSTV_HERE|version|http_port。"""
    import socket
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    try:
        sock.bind(('0.0.0.0', port))
    except Exception as e:  # noqa
        log('UDP 服务发现绑定失败（不影响 HTTP 服务）：', e)
        return

    def loop():
        while True:
            try:
                data, addr = sock.recvfrom(256)
                if DISCOVERY_MAGIC in data:
                    reply = ('PSTV_HERE|%s|%d' % (SERVER_VERSION, http_port)).encode('ascii')
                    sock.sendto(reply, addr)
            except Exception:
                break

    threading.Thread(target=loop, daemon=True).start()
    log('局域网服务发现已启用：UDP %d（PSTV_DISCOVER → PSTV_HERE）' % port)


# ---------------------------------------------------------------- 在线抓取与装配

def warm_up(cache_dir):
    """后台线程：优先加载预装配语料；否则 yt-dlp 在线抓字幕/元数据 → 逐视频装配。"""
    if load_prebuilt_corpus():
        return
    os.makedirs(cache_dir, exist_ok=True)
    try:
        missing = []
        for vid in VIDEO_IDS:
            has_meta = os.path.exists(os.path.join(cache_dir, vid + '.meta.json')) or os.path.exists(os.path.join(cache_dir, vid + '.info.json'))
            has_cc = F.human_sub_path(cache_dir, vid) is not None
            if not (has_meta and has_cc):
                missing.append(vid)
        if missing:
            log('在线抓取字幕/元数据：%d 个视频（%s）' % (len(missing), ', '.join(missing)))
            t0 = time.time()
            try:
                F.download(cache_dir, missing, refresh=False)
            except Exception as e:  # noqa
                log('download 异常：', e)
            log('在线抓取完成 %.1fs' % (time.time() - t0))
        for vid in VIDEO_IDS:
            try:
                meta_p = os.path.join(cache_dir, vid + '.meta.json')
                info_p = os.path.join(cache_dir, vid + '.info.json')
                if os.path.exists(meta_p):
                    slim = F.load_json(meta_p)
                elif os.path.exists(info_p):
                    meta = F.load_json(info_p)
                    slim = {k: meta.get(k) for k in ('id', 'title', 'channel', 'uploader', 'duration', 'view_count',
                                                     'upload_date', 'thumbnail', 'description', 'categories', 'tags',
                                                     'chapters', 'language')}
                else:
                    raise RuntimeError('缺少元数据')
                hp = F.human_sub_path(cache_dir, vid)
                if not hp:
                    v0 = corpus_fallback(vid)
                    if v0:
                        v0 = dict(v0)
                        v0['onlineAt'] = datetime.now(TZ_CN).isoformat(timespec='seconds')
                        STATE['videos'][vid] = v0
                        log('[ready-asr] %s 仅自动字幕（预装配语料兜底）· 句 %d 节 %d' % (vid, v0['totalSentences'], v0['totalSections']))
                        continue
                    raise RuntimeError('缺少英文字幕')
                human = F.read_human_events(hp)
                asr = F.read_asr_words(os.path.join(cache_dir, vid + '.en-orig.json3'))
                v = F.build_video(vid, slim, human, asr, max_preview_sections=10000)
                if not v:
                    raise RuntimeError('字幕解析后无有效句子')
                v['onlineAt'] = datetime.now(TZ_CN).isoformat(timespec='seconds')
                STATE['videos'][vid] = v
                log('[ready] %s %s %s wpm | %s | 句 %d 节 %d' % (vid, v['level'], v['wpm'], v['title'][:44], v['totalSentences'], len(v['sections'])))
            except Exception as e:  # noqa
                STATE['errors'][vid] = str(e)
                log('[error] %s: %s' % (vid, e))
    finally:
        STATE['building'] = False
        STATE['ready'].set()
        material_studio.load_course_overrides(sys.modules[__name__])
        log('在线语料就绪：%d / %d' % (len(STATE['videos']), len(VIDEO_IDS)))


# ---------------------------------------------------------------- 在线取流

MEDIA = {}             # vid -> 内存会话 {buf: bytearray, done, err, total, cond, ...}
MEDIA_LOCK = threading.Lock()
MEDIA_ORDER = []       # LRU 顺序
MEDIA_MAX = 3          # 内存里最多保留 3 个视频的音频（约 3 × 19 MB）
MEDIA_MAX_BYTES = 64 * 1024 * 1024


def ensure_media(vid):
    """确保 vid 的在线音频正在/已经拉入服务端内存缓冲（yt-dlp 管道 → bytearray，不写磁盘文件）。"""
    with MEDIA_LOCK:
        s = MEDIA.get(vid)
        if s is not None and not s['err']:
            if vid in MEDIA_ORDER:
                MEDIA_ORDER.remove(vid)
            MEDIA_ORDER.append(vid)
            return s
        s = {'buf': bytearray(), 'done': False, 'err': None, 'total': 0,
             'cond': threading.Condition(), 'startedAt': time.time(), 'updatedAt': time.time(),
             'downloadMs': -1, 'hits': 0, 'bytesLogged': 0}
        MEDIA[vid] = s
        MEDIA_ORDER.append(vid)
        # LRU 淘汰已完成且非当前的旧会话
        for old in list(MEDIA_ORDER):
            if len(MEDIA_ORDER) <= MEDIA_MAX:
                break
            o = MEDIA.get(old)
            if old != vid and o is not None and o['done']:
                MEDIA_ORDER.remove(old)
                MEDIA.pop(old, None)
                log('[media] 内存淘汰 %s（保留最近 %d 个）' % (old, MEDIA_MAX))
    threading.Thread(target=_download_media, args=(vid, s), daemon=True, name='media-' + vid).start()
    return s


def _download_media(vid, sess):
    """把在线音频拉入服务端内存缓冲；YouTube 偶发 403（短时抖动）时逐步拉长间隔重试（最多 6 次）。"""
    cmd = ['yt-dlp', '--no-warnings', '--no-playlist', '--quiet', '--no-progress',
           '-f', 'bestaudio[ext=m4a]/bestaudio/best', '-o', '-',
           'https://www.youtube.com/watch?v=' + vid]
    last_err = ''
    total_ms = 0
    backoff = (0.4, 0.8, 1.2, 1.8, 2.5)
    for attempt in range(6):
        t0 = time.time()
        rc = -1
        try:
            p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            err_lines = []

            def _drain():
                try:
                    for ln in p.stderr:
                        err_lines.append(ln.decode('utf-8', 'replace'))
                        del err_lines[:-8]
                except Exception:
                    pass
            threading.Thread(target=_drain, daemon=True).start()
            buf = sess['buf']
            while True:
                chunk = p.stdout.read(65536)
                if not chunk:
                    break
                with sess['cond']:
                    buf.extend(chunk)
                    sess['updatedAt'] = time.time()
                    sess['cond'].notify_all()
                if len(buf) > MEDIA_MAX_BYTES:
                    p.kill()
                    raise RuntimeError('音频超过内存上限')
            rc = p.wait(timeout=30)
            total_ms += int((time.time() - t0) * 1000)
            if rc == 0 and len(buf) > 0:
                with sess['cond']:
                    sess['total'] = len(buf)
                    sess['done'] = True
                    sess['downloadMs'] = total_ms
                    sess['err'] = None
                    sess['attempts'] = attempt + 1
                    sess['cond'].notify_all()
                log('[media] %s 拉流完成 %d KB 用时 %dms 尝试 %d 次' % (vid, len(buf) // 1024, total_ms, attempt + 1))
                return
            last_err = 'rc=%d %s' % (rc, ' | '.join(x.strip() for x in err_lines[-3:])[:240])
        except Exception as e:  # noqa
            last_err = repr(e)[:200]
        log('[media] %s 拉流失败（第 %d 次）：%s' % (vid, attempt + 1, last_err))
        with sess['cond']:
            if sess['buf']:
                sess['buf'] = bytearray()
        time.sleep(backoff[min(attempt, len(backoff) - 1)])
    with sess['cond']:
        sess['err'] = last_err or 'download failed'
        sess['total'] = 0
        sess['done'] = True
        sess['downloadMs'] = total_ms
        sess['cond'].notify_all()
    log('[media] %s 拉流最终失败：%s' % (vid, last_err))


def stream_info(vid):
    """在线取流入口：已映射 B 站音频的课程直接返回代理地址（按需解析，无需预缓冲）；其余走 YouTube 内存缓冲。"""
    now = time.time()
    if LOCAL_MAC and find_local_media(vid):
        return {
            'videoId': vid, 'url': '/api/audio/' + vid, 'proxy': '/api/audio/' + vid,
            'mime': 'audio/mp4', 'format': 'm4a', 'source': 'local-file',
            'resolveMs': 0, 'requestMs': 0, 'resolvedAt': now,
            'expiresAt': int(now + 3600), 'expiresInSec': 3600, 'cached': True, 'bufferKB': 0,
        }
    if vid in BILI_MAP:
        m = BILI_MAP[vid]
        return {
            'videoId': vid,
            'url': '/api/audio/' + vid,
            'proxy': '/api/audio/' + vid,
            'mime': 'audio/mp4',
            'format': 'm4a',
            'source': 'bilibili',
            'bvid': m.get('bvid', ''),
            'resolveMs': 0,
            'requestMs': 0,
            'resolvedAt': now,
            'expiresAt': int(now + 1800),
            'expiresInSec': 1800,
            'cached': False,
            'bufferKB': 0,
        }
    if not check_youtube():
        return {
            'videoId': vid,
            'url': '/api/audio/' + vid,
            'proxy': '/api/audio/' + vid,
            'mime': 'audio/mp4',
            'format': 'm4a',
            'source': 'unavailable',
            'available': False,
            'error': 'youtube_unreachable',
            'resolveMs': 0,
            'requestMs': 0,
            'resolvedAt': now,
            'expiresAt': int(now + 1200),
            'expiresInSec': 1200,
            'cached': False,
            'bufferKB': 0,
        }
    t0 = time.time()
    s = ensure_media(vid)
    ms = int((time.time() - t0) * 1000)
    return {
        'videoId': vid,
        'url': '/api/audio/' + vid,
        'proxy': '/api/audio/' + vid,
        'mime': 'audio/mp4',
        'format': 'm4a',
        'source': 'youtube',
        'available': True,
        'resolveMs': ms,
        'requestMs': ms,
        'resolvedAt': now,
        'expiresAt': int(now + 1200),
        'expiresInSec': 1200,
        'cached': bool(s['done']),
        'bufferKB': len(s['buf']) // 1024,
    }


# ---------------------------------------------------------------- HTTP

def find_local_media(vid):
    """查找本机磁盘已落地的课程音频（导入课程与已缓存的原生课程）。"""
    if not LOCAL_MAC:
        return None
    p = LOCAL_MEDIA.get(vid)
    if p and os.path.isfile(p) and os.path.getsize(p) > 32_768:
        return p
    media_dir = os.path.join(LOCAL_DATA_DIR, 'media')
    for ext in ('.m4a', '.mp4', '.m4s'):
        q = os.path.join(media_dir, vid + ext)
        if os.path.isfile(q) and os.path.getsize(q) > 32_768:
            return q
    return None


def custom_courses_file():
    return os.path.join(LOCAL_DATA_DIR, 'custom_courses.json')


def persist_local_custom_courses():
    items = []
    for vid in CUSTOM_IDS:
        v = STATE['videos'].get(vid)
        if not v:
            continue
        items.append({'video': v, 'audioPath': LOCAL_MEDIA.get(vid, find_local_media(vid) or '')})
    try:
        tmp = custom_courses_file() + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            json.dump({'items': items}, f, ensure_ascii=False, separators=(',', ':'))
        os.replace(tmp, custom_courses_file())
    except Exception as e:  # noqa
        log('[local] 持久化自定义课程失败：', e)


def load_local_custom_courses():
    if not LOCAL_MAC:
        return
    fp = custom_courses_file()
    if not os.path.exists(fp):
        return
    try:
        with open(fp, 'r', encoding='utf-8') as f:
            data = json.load(f)
        added = 0
        for it in (data.get('items') or []):
            v = it.get('video')
            ap = it.get('audioPath') or ''
            if not isinstance(v, dict) or not v.get('id'):
                continue
            vid = v['id']
            STATE['videos'][vid] = v
            if vid not in VIDEO_IDS:
                VIDEO_IDS.append(vid)
            if vid not in CUSTOM_IDS:
                CUSTOM_IDS.append(vid)
            if ap and os.path.isfile(ap):
                LOCAL_MEDIA[vid] = ap
            # 修复 v1.4.0 写入的 thumbnail（曾误拼 i.ytimg.com/vi/imp_xxx 导致封面 404）
            v['thumbnail'] = '/api/cover/' + vid
            v.setdefault('coverRemoteUrl', '')
            added += 1
        persist_local_custom_courses()
        threading.Thread(target=_backfill_local_covers, daemon=True, name='local-cover-backfill').start()
        log('[local] 已恢复本机导入课程：%d 门' % added)
    except Exception as e:  # noqa
        log('[local] 读取自定义课程失败：', e)


def _backfill_local_covers():
    """启动后在后台为历史导入课程补齐本机封面文件。"""
    try:
        import local_import
        for vid in list(CUSTOM_IDS):
            v = STATE['videos'].get(vid) or {}
            local_import.ensure_cover_file(vid, v.get('coverRemoteUrl') or '', v.get('customUrl') or '')
    except Exception as e:  # noqa
        log('[local] 封面回填失败：', e)


def _is_avc_mp4(path):
    """确认 MP4 编码为 H.264（avc1）：避免 AVPlayer 遇到 B站/YouTube AV1(mp4) 流能读时长但黑屏的问题。"""
    try:
        sz = os.path.getsize(path)
        with open(path, 'rb') as f:
            head = f.read(min(sz, 4 * 1024 * 1024))
            if b'avc1' in head:
                return True
            if sz > 4 * 1024 * 1024:
                f.seek(max(0, sz - 4 * 1024 * 1024))
                if b'avc1' in f.read():
                    return True
    except OSError:
        return False
    return False


def local_video_file(vid):
    if not LOCAL_MAC or not re.match(r'^[A-Za-z0-9_-]+$', vid or ''):
        return None
    v = STATE['videos'].get(vid)
    if isinstance(v, dict):
        lvp = str(v.get('localVideoPath') or '').strip()
        if lvp and os.path.isfile(lvp) and os.path.getsize(lvp) > 4096:
            return lvp
        if v.get('sourceType') == 'local_video':
            return None
    p = os.path.join(LOCAL_DATA_DIR, 'video', vid + '.mp4')
    if os.path.isfile(p) and os.path.getsize(p) > 32_768:
        if _is_avc_mp4(p):
            return p
        try:
            os.remove(p)
        except OSError:
            pass
    return None


VIDEO_PREP_LOCKS = {}
VIDEO_PREP_GUARD = threading.Lock()


def prepare_local_video(vid):
    """本机模式原视频落地：本地视频直接返回托管路径；在线课程由 yt-dlp 拉取单文件 MP4。"""
    cached = local_video_file(vid)
    if cached:
        return cached
    if vid not in STATE['videos'] or vid not in VIDEO_IDS:
        raise RuntimeError('未知课程 ID')
    vv = STATE['videos'][vid]
    if vv.get('sourceType') == 'local_video':
        raise RuntimeError('LOCAL_VIDEO_MISSING:' + str(vv.get('localVideoPath') or ''))
    if vv.get('noOriginalVideo') or vv.get('audioSource') == 'tts':
        raise RuntimeError('该课程为纯音频 / TTS 材料，没有原视频画面')
    with VIDEO_PREP_GUARD:
        lk = VIDEO_PREP_LOCKS.setdefault(vid, threading.Lock())
    with lk:
        cached = local_video_file(vid)
        if cached:
            return cached
        v = STATE['videos'][vid]
        vdir = os.path.join(LOCAL_DATA_DIR, 'video')
        os.makedirs(vdir, exist_ok=True)
        custom_url = str(v.get('customUrl') or '').strip()
        if custom_url.startswith('http'):
            page_url = custom_url
        elif vid in BILI_MAP and BILI_MAP[vid].get('bvid'):
            page_url = 'https://www.bilibili.com/video/' + BILI_MAP[vid]['bvid']
        else:
            raw_id = vid[4:] if vid.startswith('imp_') and vid[4:].isalnum() and not vid[4:].startswith('BV') else vid
            page_url = 'https://www.youtube.com/watch?v=' + raw_id

        out_tpl = os.path.join(vdir, vid + '.%(ext)s')
        # 强制 H.264 (avc1) 编码：B站/YouTube 常提供 AV1 编码的 mp4，部分环境 AVPlayer 解码黑屏；H.264 全机型通吃
        selector = ('best[ext=mp4][vcodec^=avc][height<=480][vcodec!=none]/'
                    'best[ext=mp4][vcodec^=avc]/'
                    'bv*[ext=mp4][vcodec^=avc][height<=480]/'
                    'bv*[ext=mp4][vcodec^=avc]')
        cmd = [sys.executable, '-m', 'yt_dlp', '--no-warnings', '--no-playlist', '--no-update',
               '--retries', '2', '--extractor-retries', '2', '--socket-timeout', '25',
               '-f', selector, '-o', out_tpl, page_url]
        env = dict(os.environ)
        env['PYTHONDONTWRITEBYTECODE'] = '1'
        env.setdefault('DENO_NO_UPDATE_CHECK', '1')
        last_err = ''
        for attempt in range(2):
            r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=420, env=env)
            if r.returncode == 0:
                got = local_video_file(vid)
                if got:
                    log('[local] %s 原视频已落盘 %s（%.1f MB）' % (vid, got, os.path.getsize(got) / 1048576.0))
                    return got
            lines = [ln.strip() for ln in r.stderr.decode('utf-8', 'replace').splitlines() if ln.strip()]
            last_err = ' | '.join(lines[-2:])[:260] or ('rc=%d' % r.returncode)
            log('[local] %s 原视频下载第 %d 次失败：%s' % (vid, attempt + 1, last_err))
        raise RuntimeError('本机原视频下载失败：' + last_err)


def register_local_custom_course(v, audio_path, is_bili):
    vid = v['id']
    with MEDIA_LOCK:
        STATE['videos'][vid] = v
        if vid not in VIDEO_IDS:
            VIDEO_IDS.append(vid)
        if vid in CUSTOM_IDS:
            CUSTOM_IDS.remove(vid)
        CUSTOM_IDS.insert(0, vid)
        if audio_path:
            LOCAL_MEDIA[vid] = audio_path
        v['audioPlayable'] = True
        if v.get('audioSource') not in ('tts', 'local'):
            v['audioSource'] = 'bilibili' if (is_bili or vid in BILI_MAP) else 'youtube'
    persist_local_custom_courses()


LOCAL_YT_DL_LOCK = threading.Lock()


def ensure_local_media_download(vid):
    """本机模式下非 B 站映射课程：直接用内嵌 yt-dlp 把音频下载到本地磁盘（带锁防并发重下），随后走文件 Range。"""
    existing = find_local_media(vid)
    if existing:
        return existing
    with LOCAL_YT_DL_LOCK:
        existing = find_local_media(vid)
        if existing:
            return existing
        media_dir = os.path.join(LOCAL_DATA_DIR, 'media')
        os.makedirs(media_dir, exist_ok=True)
        out_tpl = os.path.join(media_dir, vid + '.%(ext)s')
        yt_dlp_cmd = [sys.executable, '-m', 'yt_dlp', '--no-warnings', '--no-playlist', '--no-update',
                      '-f', 'bestaudio[ext=m4a]/bestaudio[ext=mp4]', '--force-overwrites',
                      '-o', out_tpl, 'https://www.youtube.com/watch?v=' + vid]
        import subprocess as sp
        last_err = ''
        for attempt in range(3):
            r = sp.run(yt_dlp_cmd, stdout=sp.PIPE, stderr=sp.PIPE, timeout=420)
            if r.returncode == 0:
                got = find_local_media(vid)
                if got:
                    LOCAL_MEDIA[vid] = got
                    return got
            err = r.stderr.decode('utf-8', 'replace')
            lines = [ln.strip() for ln in err.splitlines() if ln.strip()]
            last_err = ' | '.join(lines[-2:])[:240] or ('rc=%d' % r.returncode)
            log('[local] %s 本机音频下载第 %d 次失败：%s' % (vid, attempt + 1, last_err))
            time.sleep(1.5 * (attempt + 1))
        raise RuntimeError('本机 YouTube 音频下载失败：' + last_err)


_SRS_STORE = None
_SRS_STORE_LOCK = threading.Lock()


def _get_srs_store():
    global _SRS_STORE
    with _SRS_STORE_LOCK:
        if _SRS_STORE is None:
            import srs_store
            if LOCAL_MAC and LOCAL_DATA_DIR:
                p = os.path.join(LOCAL_DATA_DIR, 'srs_sync_store.json')
            else:
                p = os.path.join(os.path.expanduser('~'), '.parrot_shadowing', 'srs_sync_store.json')
            _SRS_STORE = srs_store.SrsStore(p)
        return _SRS_STORE


_ACCOUNT_STORE = None
_ACCOUNT_STORE_LOCK = threading.Lock()


def _get_account_store():
    """账号与学习进度云同步存储：云端使用服务账号 HOME/.parrot_shadowing，本机模式落在本地数据目录。"""
    global _ACCOUNT_STORE
    with _ACCOUNT_STORE_LOCK:
        if _ACCOUNT_STORE is None:
            import account_store
            base_dir = os.environ.get('SHADOW_ACCOUNT_DATA_DIR', '').strip()
            if not base_dir:
                base_dir = LOCAL_DATA_DIR if (LOCAL_MAC and LOCAL_DATA_DIR) else os.path.join(os.path.expanduser('~'), '.parrot_shadowing')
            os.makedirs(base_dir, exist_ok=True)
            _ACCOUNT_STORE = account_store.AccountStore(os.path.join(base_dir, 'accounts.sqlite'))
        return _ACCOUNT_STORE


_VIDEO_SYNC_STORE = None
_VIDEO_SYNC_LOCK = threading.Lock()


def _get_video_sync_store():
    global _VIDEO_SYNC_STORE
    with _VIDEO_SYNC_LOCK:
        if _VIDEO_SYNC_STORE is None:
            import video_sync_store
            if LOCAL_MAC and LOCAL_DATA_DIR:
                base_dir = LOCAL_DATA_DIR
            else:
                base_dir = os.path.join(os.path.expanduser('~'), '.parrot_shadowing')
            _VIDEO_SYNC_STORE = video_sync_store.VideoSyncStore(base_dir)
        return _VIDEO_SYNC_STORE


def lite_video(v, yt_ok=None):
    """语料册条目：保留全部元数据与小节摘要，去掉句子正文与精讲长文等重字段。"""
    lite = {k: v[k] for k in v if k not in ('sections', 'chapters', 'restSections', 'aiLessons')}
    lite['sections'] = [{k: s[k] for k in s if k != 'sentences'} for s in v['sections']]
    lite['restSections'] = [{k: s[k] for k in s if k != 'sentences'} for s in v.get('restSections', [])]
    is_bili = v.get('id') in BILI_MAP
    if yt_ok is None:
        yt_ok = check_youtube()
    if LOCAL_MAC and v.get('customLocal'):
        is_bili = (is_bili or v.get('audioSource') == 'bilibili')
    local_file = find_local_media(v['id'])
    lite['audioSource'] = v.get('audioSource') if v.get('audioSource') in ('tts', 'local') else ('bilibili' if is_bili else 'youtube')
    lite['audioPlayable'] = bool(is_bili or yt_ok or local_file or v.get('audioSource') in ('tts', 'local'))
    if LOCAL_MAC and (v.get('customLocal') or str(v.get('id', '')).startswith('imp_')):
        lite['thumbnail'] = '/api/cover/' + v['id']
    return lite


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    server_version = 'ShadowOnline/' + SERVER_VERSION

    def log_message(self, fmt, *args):  # 默认 stderr 太吵；统一走 log()
        pass

    def _send(self, code, obj, ctype='application/json; charset=utf-8'):
        body = obj if isinstance(obj, bytes) else json.dumps(obj, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
        self.send_response(code)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Access-Control-Allow-Origin', '*')
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _serve_bili_audio(self, vid):
        """B 站音频 CDN 透传代理：按 Range 直连签名直链，首包快、不占服务端内存。"""
        import urllib.request
        m = BILI_MAP[vid]
        rng = self.headers.get('Range') or 'bytes=0-'
        t0 = time.time()
        last_err = None
        for attempt in range(2):
            try:
                c = bili_audio_url(m['bvid'], m['cid'], refresh=(attempt > 0))
                req = urllib.request.Request(c['url'], headers={
                    'User-Agent': BILI_UA,
                    'Referer': BILI_REFERER,
                    'Range': rng,
                })
                with urllib.request.urlopen(req, timeout=25) as r:
                    status = r.status
                    ctype = r.headers.get('Content-Type') or c['mime']
                    if not ctype or 'octet-stream' in ctype or ctype.startswith('video/'):
                        ctype = 'audio/mp4'
                    crange = r.headers.get('Content-Range')
                    clen = r.headers.get('Content-Length')
                    self.send_response(status)
                    self.send_header('Content-Type', ctype)
                    if clen:
                        self.send_header('Content-Length', clen)
                    self.send_header('Accept-Ranges', 'bytes')
                    if crange:
                        self.send_header('Content-Range', crange)
                    self.send_header('Cache-Control', 'no-store')
                    self.send_header('Access-Control-Allow-Origin', '*')
                    self.end_headers()
                    sent = 0
                    while True:
                        chunk = r.read(65536)
                        if not chunk:
                            break
                        self.wfile.write(chunk)
                        sent += len(chunk)
                    try:
                        self.wfile.flush()
                    except Exception:  # noqa
                        pass
                    log('[bili] %s %s/%s range=%s → %d %dKB %dms' % (
                        vid, m['bvid'], m['cid'], rng[:24], status, sent // 1024,
                        int((time.time() - t0) * 1000)))
                    self.close_connection = True
                    return status
            except urllib.error.HTTPError as e:
                last_err = 'HTTP %s' % e.code
                if e.code in (403, 401, 404) and attempt == 0:
                    continue
                if e.code == 416:
                    self.send_response(416)
                    self.send_header('Content-Range', e.headers.get('Content-Range', 'bytes */0'))
                    self.send_header('Content-Length', '0')
                    self.end_headers()
                    self.close_connection = True
                    return 416
                break
            except Exception as e:  # noqa
                last_err = repr(e)[:180]
                break
        log('[bili] %s 音频代理失败：%s' % (vid, last_err))
        self._send(502, {'error': 'bili audio unavailable', 'detail': last_err})
        self.close_connection = True
        return 502

    def _serve_local_file(self, path, ctype='audio/mp4'):
        """本机磁盘文件 Range 直出（音频/视频/封面图，支持 200 / 206 / 416）。"""
        try:
            total = os.path.getsize(path)
        except OSError:
            self._send(404, {'error': 'file_missing'})
            self.close_connection = True
            return 404
        rng = (self.headers.get('Range') or '').strip()
        start, end, status = 0, total - 1, 200
        if rng.startswith('bytes='):
            m = re.match(r'(\d*)-(\d*)$', rng[6:])
            if not m:
                self.send_response(416)
                self.send_header('Content-Range', 'bytes */%d' % total)
                self.send_header('Content-Length', '0')
                self.end_headers()
                self.close_connection = True
                return 416
            ga, gb = m.group(1), m.group(2)
            if ga == '' and gb != '':
                n_tail = int(gb)
                start = max(0, total - n_tail); end = total - 1
            else:
                start = int(ga) if ga else 0
                end = int(gb) if gb else total - 1
            if start >= total or start > end:
                self.send_response(416)
                self.send_header('Content-Range', 'bytes */%d' % total)
                self.send_header('Content-Length', '0')
                self.end_headers()
                self.close_connection = True
                return 416
            end = min(end, total - 1)
            status = 206
        n = max(0, end - start + 1)
        self.send_response(status)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(n))
        self.send_header('Accept-Ranges', 'bytes')
        if status == 206:
            self.send_header('Content-Range', 'bytes %d-%d/%d' % (start, end, total))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Access-Control-Allow-Origin', '*')
        self.end_headers()
        try:
            with open(path, 'rb') as f:
                f.seek(start)
                rem = n
                while rem > 0:
                    chunk = f.read(min(65536, rem))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    rem -= len(chunk)
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception as e:  # noqa
            log('[local] 本地音频发送异常 %r' % e)
        self.close_connection = True
        return status

    def _serve_audio(self, vid):
        """音频流代理：本机模式优先本地文件直出/落盘，B 站映射走 CDN Range 透传，云端其余走内存缓冲。"""
        if vid not in VIDEO_IDS:
            self._send(404, {'error': 'unknown video', 'videoId': vid}); return 404
        if LOCAL_MAC:
            local_p = find_local_media(vid)
            if local_p:
                return self._serve_local_file(local_p)
            if vid not in BILI_MAP:
                if not check_youtube():
                    self._send(502, {'error': 'audio_unavailable',
                                     'detail': '本机暂时连不上 YouTube：可在「设置 → 本机引擎」配置代理，或改用哔哩哔哩链接'})
                    self.close_connection = True
                    return 502
                try:
                    local_p = ensure_local_media_download(vid)
                    return self._serve_local_file(local_p)
                except Exception as e:  # noqa
                    self._send(502, {'error': 'audio_unavailable', 'detail': str(e)[:240]})
                    self.close_connection = True
                    return 502
        if vid in BILI_MAP:
            return self._serve_bili_audio(vid)
        if not check_youtube():
            self._send(502, {'error': 'audio_unavailable',
                             'detail': 'YouTube 不可达且该课程尚未映射哔哩哔哩音频源'})
            self.close_connection = True
            return 502
        rng = self.headers.get('Range')
        t0 = time.time()
        s = ensure_media(vid)
        with s['cond']:
            if not s['done']:
                s['cond'].wait_for(lambda: s['done'], timeout=45)
        wait_ms = int((time.time() - t0) * 1000)
        if s['err'] or not s['done']:
            log('[media] %s 缓冲未就绪 err=%r wait=%dms' % (vid, s['err'], wait_ms))
            self._send(502, {'error': 'media buffer not ready', 'detail': str(s['err'])})
            self.close_connection = True
            return 502
        with MEDIA_LOCK:
            s['hits'] += 1
            if vid in MEDIA_ORDER:
                MEDIA_ORDER.remove(vid)
            MEDIA_ORDER.append(vid)
        data = s['buf']
        total = len(data)
        start, end, status = 0, total - 1, 200
        if rng:
            m = re.match(r'bytes=(\d*)-(\d*)$', rng.strip())
            if m:
                ga, gb = m.group(1), m.group(2)
                if ga == '' and gb != '':
                    start = max(0, total - int(gb)); end = total - 1
                else:
                    start = int(ga) if ga else 0
                    end = int(gb) if gb else total - 1
                if start >= total or start > end or (gb != '' and end < start):
                    self.send_response(416)
                    self.send_header('Content-Range', 'bytes */%d' % total)
                    self.send_header('Content-Length', '0')
                    self.end_headers()
                    self.close_connection = True
                    log('[media] %s range=%r 416 total=%d wait=%dms' % (vid, rng, total, wait_ms))
                    return 416
                end = min(end, total - 1)
                status = 206
        n = end - start + 1
        log('[media] %s 请求 range=%r ua=%s → %d %d-%d/%d 缓冲等待 %dms (拉流用时 %dms)' % (
            vid, rng, (self.headers.get('User-Agent') or '')[:32], status, start, end, total, wait_ms, s['downloadMs']))
        self.send_response(status)
        self.send_header('Content-Type', 'audio/mp4')
        self.send_header('Content-Length', str(n))
        self.send_header('Accept-Ranges', 'bytes')
        if status == 206:
            self.send_header('Content-Range', 'bytes %d-%d/%d' % (start, end, total))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Access-Control-Allow-Origin', '*')
        self.end_headers()
        sent = 0
        try:
            pos = start
            while pos <= end:
                chunk = data[pos:pos + 65536]
                self.wfile.write(chunk)
                sent += len(chunk)
                pos += len(chunk)
            try:
                self.wfile.flush()
            except Exception:
                pass
            log('[media] %s 发送完成 %d KB（%d-%d）' % (vid, sent // 1024, start, end))
        except (BrokenPipeError, ConnectionResetError):
            log('[media] %s 客户端断开，已发送 %d KB' % (vid, sent // 1024))
        except Exception as e:  # noqa
            log('[media] %s 发送中断 %r（已发送 %d KB）' % (vid, e, sent // 1024))
        self.close_connection = True
        return status

    def do_GET(self):
        t0 = time.time()
        u = urllib.parse.urlparse(self.path)
        path = u.path.rstrip('/') or '/'
        code = 200
        try:
            if path == '/':
                self._send(200, {'service': 'shadowing-online', 'version': SERVER_VERSION,
                                 'endpoints': ['/api/health', '/api/catalog', '/api/video/<id>', '/api/stream/<id>', '/api/audio/<id>', 'POST /api/ai',
                                               'POST /api/auth/register', 'POST /api/auth/login', 'GET /api/sync/progress', 'POST /api/sync/progress']})
            elif path.startswith('/api/auth/') or path.startswith('/api/sync/'):
                import account_routes
                code = account_routes.handle_get(self, path, u.query, _get_account_store())
            elif path == '/api/search':
                q = urllib.parse.parse_qs(u.query or '')
                query = ((q.get('q') or [''])[0]).strip()[:120]
                limit = min(300, max(1, int((q.get('limit') or ['80'])[0] or 80)))
                scope = ((q.get('scope') or ['all'])[0]).strip()
                items, total = [], 0
                if query:
                    toks = [t.lower() for t in query.split() if t]
                    try:
                        phrase = query.lower()
                        with MEDIA_LOCK:
                            vids_iter = list(STATE['videos'].items())
                        for vid, vv in vids_iter:
                            is_custom = bool(vv.get('customLocal')) or str(vid).startswith('imp_')
                            if scope == 'custom' and not is_custom:
                                continue
                            ctitle = vv.get('title') or vid
                            for sec in (vv.get('sections') or []):
                                sn = int(sec.get('n') or 0)
                                for s in (sec.get('sentences') or []):
                                    txt = s.get('text') or ''
                                    low = txt.lower()
                                    ok = (phrase in low) if len(toks) == 1 else all(t in low for t in toks)
                                    if ok:
                                        total += 1
                                        if len(items) < limit:
                                            items.append({
                                                'vid': vid, 'courseTitle': ctitle, 'sectionN': sn,
                                                'startMs': int(s.get('startMs') or 0), 'endMs': int(s.get('endMs') or 0),
                                                'text': txt, 'zh': s.get('zh') or '', 'level': vv.get('level') or '',
                                                'durationSec': vv.get('durationSec') or 0,
                                                'custom': is_custom,
                                            })
                    except Exception as e:  # noqa
                        log('[search] 检索异常：', e)
                self._send(200, {'ok': True, 'query': query, 'total': total, 'items': items})
            elif path == '/api/srs':
                st = _get_srs_store()
                self._send(200, {'ok': True, 'items': st.all_cards(), 'serverTime': time.time()})
            elif path == '/api/video-sync/check':
                q = urllib.parse.parse_qs(u.query or '')
                md5 = (q.get('md5') or [''])[0].strip().lower()
                summary = _get_video_sync_store().check(md5)
                if summary:
                    self._send(200, {'ok': True, 'found': True, 'summary': summary})
                else:
                    self._send(200, {'ok': True, 'found': False, 'summary': None})
            elif path == '/api/video-sync/pull':
                q = urllib.parse.parse_qs(u.query or '')
                md5 = (q.get('md5') or [''])[0].strip().lower()
                bundle = _get_video_sync_store().pull(md5)
                if not bundle:
                    code = 404; self._send(404, {'ok': False, 'found': False, 'detail': '服务器暂无该视频 MD5 的课程缓存'})
                else:
                    self._send(200, {
                        'ok': True, 'found': True,
                        'md5': bundle.get('md5'),
                        'video': bundle.get('video'),
                        'aiLessons': bundle.get('aiLessons') or [],
                        'mindMap': bundle.get('mindMap'),
                        'hasAudio': bool(bundle.get('hasAudio')),
                        'audioSizeBytes': int(bundle.get('audioSizeBytes') or 0),
                        'enrichmentState': bundle.get('enrichmentState') or '',
                        'updatedAt': bundle.get('updatedAt') or 0,
                    })
            elif path == '/api/video-sync/audio':
                q = urllib.parse.parse_qs(u.query or '')
                md5 = (q.get('md5') or [''])[0].strip().lower()
                ap = _get_video_sync_store().audio_file_path(md5)
                if not ap:
                    code = 404; self._send(404, {'ok': False, 'detail': '服务器暂无该视频 MD5 的同步音频'})
                else:
                    sz = os.path.getsize(ap)
                    self.send_response(200)
                    self.send_header('Content-Type', 'audio/mp4')
                    self.send_header('Content-Length', str(sz))
                    self.send_header('Cache-Control', 'no-cache')
                    self.end_headers()
                    with open(ap, 'rb') as af:
                        while True:
                            chunk = af.read(262144)
                            if not chunk:
                                break
                            self.wfile.write(chunk)
            elif path == '/api/health':
                self._send(200, {
                    'ok': True, 'service': 'shadowing-online', 'version': SERVER_VERSION,
                    'ready': STATE['ready'].is_set() and not STATE['building'],
                    'building': STATE['building'], 'videosReady': len(STATE['videos']), 'videosTotal': len(VIDEO_IDS),
                    'errors': STATE['errors'], 'uptimeSec': int(time.time() - STATE['started_at']),
                    'serverTime': datetime.now(TZ_CN).isoformat(timespec='seconds'),
                    'discoveryPort': DISCOVERY_PORT,
                    'corpusMode': STATE.get('corpusMode', 'online'),
                    'biliMapped': len(BILI_MAP),
                    'audioPlayableCount': (sum(1 for vv in STATE['videos'].values() if find_local_media(vv['id']) or vv['id'] in BILI_MAP or check_youtube()) if LOCAL_MAC else len(BILI_MAP)),
                    'biliPlayurlOk': BILI_STATS['playurlOk'],
                    'lastMapRefreshAt': BILI_STATS['lastMapRefreshAt'],
                    'youtubeReachable': check_youtube(),
                    'audioMode': 'bilibili-first' if BILI_MAP else 'youtube',
                    'lanIps': lan_ips(),
                    'llm': llm_status(),
                })
            elif path == '/api/custom/import_status' and LOCAL_MAC:
                import local_import
                q = urllib.parse.parse_qs(u.query or '')
                jid = (q.get('id') or [''])[0]
                j = local_import.get_job(jid)
                if not j:
                    code = 404; self._send(404, {'ok': False, 'error': 'unknown_job'})
                else:
                    self._send(200, {'ok': True, 'job': j})
            elif path == '/api/local/capabilities' and LOCAL_MAC:
                import whisper_local, soe_client, zh_translate
                cfg = LLM.get('base') or 'http://127.0.0.1:11434/v1'
                self._send(200, {
                    'ok': True,
                    'version': SERVER_VERSION,
                    'llm': llm_status(),
                    'ollamaModels': zh_translate.list_ollama_models(cfg) or zh_translate.list_ollama_models('http://127.0.0.1:11434/v1'),
                    'whisper': whisper_local.status(),
                    'soe': soe_client.public_config(LOCAL_DATA_DIR),
                })
            elif path == '/api/local/llm_config' and LOCAL_MAC:
                self._send(200, {'ok': True, 'llm': llm_status()})
            elif path == '/api/soe/config':
                import soe_client
                self._send(200, {'ok': True, 'config': soe_client.public_config(soe_config_dir())})
            elif path == '/api/local/soe_config' and LOCAL_MAC:
                import soe_client
                self._send(200, {'ok': True, 'config': soe_client.public_config(LOCAL_DATA_DIR)})
            elif path == '/api/local/video_config' and LOCAL_MAC:
                import local_video
                self._send(200, {'ok': True, 'config': local_video.load_video_config(LOCAL_DATA_DIR)})
            elif path == '/api/local/enrichment/status' and LOCAL_MAC:
                import local_video
                q = urllib.parse.parse_qs(u.query or '')
                vid = (q.get('id') or [''])[0].strip() or None
                self._send(200, {'ok': True, 'items': local_video.get_enrichment_statuses(sys.modules[__name__], vid)})
            elif path == '/api/local/zh_status' and LOCAL_MAC:
                import zh_translate
                q = urllib.parse.parse_qs(u.query or '')
                vid = (q.get('id') or [''])[0]
                v = STATE['videos'].get(vid)
                if not v:
                    code = 404; self._send(404, {'ok': False, 'error': 'unknown video'})
                else:
                    zh_translate.apply_cached_zh(v, LOCAL_DATA_DIR)
                    self._send(200, {'ok': True, 'progress': zh_translate.course_zh_progress(v)})
            elif path == '/api/material/models':
                self._send(200, material_studio.models_catalog(sys.modules[__name__]))
            elif path == '/api/material/status':
                q = urllib.parse.parse_qs(u.query or '')
                jid = (q.get('id') or [''])[0]
                j = material_studio.get_job(jid)
                if not j:
                    code = 404; self._send(404, {'ok': False, 'detail': 'unknown job'})
                else:
                    self._send(200, {'ok': True, 'job': j})
            elif path == '/api/material/course_cache_status':
                q = urllib.parse.parse_qs(u.query or '')
                vid = (q.get('id') or [''])[0]
                st = material_studio.course_cache_status(sys.modules[__name__], vid)
                if not st:
                    code = 404; self._send(404, {'ok': False, 'detail': 'unknown video'})
                else:
                    self._send(200, st)
            elif path == '/api/catalog':
                if not STATE['ready'].is_set():
                    STATE['ready'].wait(timeout=120)
                if STATE['building']:
                    code = 503
                    self._send(503, {'error': 'building', 'videosReady': len(STATE['videos']), 'videosTotal': len(VIDEO_IDS)})
                else:
                    ordered_ids = (CUSTOM_IDS + [x for x in VIDEO_IDS if x not in set(CUSTOM_IDS)]) if LOCAL_MAC else VIDEO_IDS
                    vids = [STATE['videos'][v] for v in ordered_ids if v in STATE['videos']]
                    meta = {
                        'source': 'parroto.app 全站课程同步（25 主题 / 1712 门）· 可播课程取 YouTube 人工 CC 英文字幕；在线服务实时装配',
                        'fetchedAt': datetime.now(TZ_CN).isoformat(timespec='seconds'),
                        'tool': 'server/app.py + yt-dlp + tools/fetch_youtube_corpus.py + tools/sync_parroto_corpus.py'
                                ' + tools/match_bili_audio.py',
                        'audioSource': '哔哩哔哩音频 CDN（已映射课程，Range 实时透传）+ YouTube 音频（其余课程）',
                        'biliMapped': len(BILI_MAP),
                        'videoCount': len(vids),
                        'totalSentences': sum(v['totalSentences'] for v in vids),
                        'totalDurationSec': sum(v['durationSec'] for v in vids),
                        'totalPreviewSentences': sum(sum(s['sentenceCount'] for s in v['sections']) for v in vids),
                        'captions': '人工 CC 英文字幕（文本/标点/句窗）+ 自动字幕（词级时间戳）对齐；v1.4 整句切分：SBD 句界 + ASR 词级校准 + DP 最优分句',
                        'levelMethod': '启发式估算：语速 wpm + 长词占比 + 平均句长；非官方 CEFR 分级',
                        'usage': '家庭内部语言学习使用；不二次发布视频或字幕，不随客户端分发。',
                        'skipped': [[k, v] for k, v in STATE['errors'].items()],
                        'online': True,
                    }
                    yt_ok = check_youtube()
                    meta['audioPlayableCount'] = sum(1 for v in vids if v.get('id') in BILI_MAP or yt_ok)
                    self._send(200, {'meta': meta, 'videos': [lite_video(v, yt_ok) for v in vids]})
            elif path.startswith('/api/video/'):
                vid = path[len('/api/video/'):]
                if vid not in VIDEO_IDS:
                    code = 404; self._send(404, {'error': 'unknown video', 'videoId': vid})
                elif not STATE['ready'].is_set():
                    STATE['ready'].wait(timeout=120)
                elif vid not in STATE['videos']:
                    code = 503; self._send(503, {'error': 'video not ready', 'detail': STATE['errors'].get(vid, '')})
                else:
                    v = dict(STATE['videos'][vid])
                    v['servedAt'] = datetime.now(TZ_CN).isoformat(timespec='seconds')
                    v['audioSource'] = 'bilibili' if vid in BILI_MAP else 'youtube'
                    if LOCAL_MAC:
                        try:
                            import zh_translate
                            zh_translate.apply_cached_zh(v, LOCAL_DATA_DIR)
                            v['zhStatus'] = zh_translate.course_zh_progress(v)
                        except Exception:
                            pass
                    if LOCAL_MAC and (v.get('customLocal') or vid.startswith('imp_')):
                        v['thumbnail'] = '/api/cover/' + vid
                        if find_local_media(vid):
                            v['audioPlayable'] = True
                            v['audioSource'] = STATE['videos'][vid].get('audioSource', v['audioSource'])
                    else:
                        v['audioPlayable'] = bool(vid in BILI_MAP or check_youtube())
                    self._send(200, v)
            elif path.startswith('/api/stream/'):
                vid = path[len('/api/stream/'):]
                if vid not in VIDEO_IDS:
                    code = 404; self._send(404, {'error': 'unknown video', 'videoId': vid})
                else:
                    info = stream_info(vid)
                    if info.get('available') is False:
                        self._send(502, {'error': 'audio_unavailable',
                                         'detail': 'YouTube 不可达且该课程尚未映射哔哩哔哩音频源',
                                         'videoId': vid, 'audioPlayable': False})
                    else:
                        self._send(200, info)
            elif path.startswith('/api/audio/'):
                vid = path[len('/api/audio/'):]
                code = self._serve_audio(vid)
            elif path.startswith('/api/cover/'):
                vid = path[len('/api/cover/'):]
                if not LOCAL_MAC:
                    code = 403; self._send(403, {'ok': False, 'detail': '封面服务仅在 Mac 本机引擎开放'})
                else:
                    import local_import
                    v = STATE['videos'].get(vid) or {}
                    cp = local_import.ensure_cover_file(vid, v.get('coverRemoteUrl') or '', v.get('customUrl') or '')
                    if cp:
                        code = self._serve_local_file(cp, ctype=local_import.image_mime_for(cp))
                    else:
                        code = 404; self._send(404, {'ok': False, 'error': 'cover_unavailable'})
            elif path.startswith('/api/video_file/'):
                vid = path[len('/api/video_file/'):]
                vp = local_video_file(vid)
                if not vp:
                    code = 404; self._send(404, {'ok': False, 'error': 'local_video_not_ready'})
                else:
                    import local_video
                    code = self._serve_local_file(vp, ctype=local_video.video_mime_for(vp))
            else:
                code = 404; self._send(404, {'error': 'not found'})
        except Exception as e:  # noqa
            code = 500
            log('ERROR', path, repr(e))
            self._send(500, {'error': str(e)[:300]})
        finally:
            log('%-34s %d %4dms' % (path[:34], code, (time.time() - t0) * 1000))

    def _read_json(self, limit=65536):
        try:
            n = int(self.headers.get('Content-Length') or 0)
        except ValueError:
            n = 0
        if n <= 0 or n > limit:
            return None
        try:
            return json.loads(self.rfile.read(n).decode('utf-8', 'replace'))
        except Exception:
            return None

    def do_POST(self):
        t0 = time.time()
        u = urllib.parse.urlparse(self.path)
        path = u.path.rstrip('/') or '/'
        code = 200
        try:
            if path.startswith('/api/auth/') or path.startswith('/api/sync/'):
                import account_routes
                code = account_routes.handle_post(self, path, _get_account_store())
            elif path.startswith('/api/material/'):
                app_mod = sys.modules[__name__]
                try:
                    if path == '/api/material/regenerate':
                        body = self._read_json(limit=262144)
                        if not isinstance(body, dict):
                            code = 400; self._send(400, {'ok': False, 'detail': '请求体需为 JSON 对象'})
                        else:
                            jid = material_studio.start_regenerate(app_mod, body)
                            self._send(200, {'ok': True, 'jobId': jid})
                    elif path == '/api/material/prefetch':
                        body = self._read_json(limit=32768) or {}
                        jid = material_studio.start_prefetch(app_mod, body)
                        self._send(200, {'ok': True, 'jobId': jid})
                    elif path == '/api/material/save_override':
                        body = self._read_json(limit=40_000_000) or {}
                        v_in = body.get('video') or body.get('course')
                        clean = material_studio.save_course_override(app_mod, v_in)
                        self._send(200, {'ok': True, 'videoId': clean['id'],
                                         'totalSentences': clean['totalSentences'],
                                         'totalSections': clean['totalSections']})
                    else:
                        code = 404; self._send(404, {'ok': False, 'error': 'not found'})
                except ValueError as e:
                    code = 400; self._send(400, {'ok': False, 'detail': str(e)[:260]})
            elif path.startswith('/api/custom/') or path.startswith('/api/local/'):
                if not LOCAL_MAC:
                    code = 403; self._send(403, {'ok': False, 'detail': '仅 Mac 本机独立引擎开放此接口'})
                elif path == '/api/local/import_material':
                    import text_material
                    body = self._read_json(limit=96_000_000)
                    if not isinstance(body, dict):
                        code = 400; self._send(400, {'ok': False, 'detail': '请求体过大或 JSON 无效（上限 96MB）'})
                    else:
                        try:
                            jid = text_material.start_material_import(body)
                            self._send(200, {'ok': True, 'jobId': jid})
                        except Exception as e:  # noqa
                            code = 400; self._send(400, {'ok': False, 'detail': str(e)[:240]})
                elif path == '/api/local/import_video':
                    import local_video
                    body = self._read_json(limit=8_000_000)
                    if not isinstance(body, dict):
                        code = 400; self._send(400, {'ok': False, 'detail': '请求体 JSON 无效'})
                    else:
                        try:
                            jid = local_video.start_local_video_import(sys.modules[__name__], body)
                            self._send(200, {'ok': True, 'jobId': jid})
                        except Exception as e:  # noqa
                            code = 400; self._send(400, {'ok': False, 'detail': str(e)[:260]})
                elif path == '/api/local/enrichment/control':
                    import local_video
                    body = self._read_json(limit=16384) or {}
                    try:
                        st = local_video.control_enrichment(
                            sys.modules[__name__],
                            str(body.get('videoId') or body.get('id') or '').strip(),
                            str(body.get('action') or '').strip(),
                            section_n=int(body.get('sectionN') or 0))
                        self._send(200, {'ok': True, 'status': st})
                    except Exception as e:  # noqa
                        code = 400; self._send(400, {'ok': False, 'detail': str(e)[:240]})
                elif path == '/api/local/video_config':
                    import local_video
                    body = self._read_json(limit=16384) or {}
                    cfg = local_video.save_video_config(LOCAL_DATA_DIR, body.get('videoDir') or '')
                    self._send(200, {'ok': True, 'config': cfg})
                elif path == '/api/local/video_path':
                    import local_video
                    body = self._read_json(limit=16384) or {}
                    try:
                        res = local_video.update_video_path(
                            sys.modules[__name__],
                            str(body.get('videoId') or body.get('id') or '').strip(),
                            str(body.get('videoPath') or '').strip())
                        self._send(200, res)
                    except Exception as e:  # noqa
                        code = 400; self._send(400, {'ok': False, 'detail': str(e)[:240]})
                elif path == '/api/local/course/delete':
                    import local_video
                    body = self._read_json(limit=16384) or {}
                    try:
                        res = local_video.delete_local_course(
                            sys.modules[__name__],
                            str(body.get('videoId') or body.get('id') or '').strip(),
                            delete_video_file=bool(body.get('deleteVideoFile')))
                        self._send(200, res)
                    except Exception as e:  # noqa
                        code = 400; self._send(400, {'ok': False, 'detail': str(e)[:240]})
                elif path == '/api/local/export_drill':
                    import text_material
                    body = self._read_json(limit=2_000_000) or {}
                    vid = str(body.get('vid') or '').strip()
                    ap = find_local_media(vid)
                    items_in = body.get('items') if isinstance(body.get('items'), list) else []
                    if not ap or not items_in:
                        code = 400; self._send(400, {'ok': False, 'detail': '课程本地音频不存在或导出句子为空'})
                    else:
                        try:
                            m4a, srt = text_material.export_drill_m4a(
                                ap, items_in[:1500], os.path.join(LOCAL_DATA_DIR, 'exports'),
                                gap_ratio=float(body.get('gapRatio') or 1.3), min_gap_ms=int(body.get('minGapMs') or 1600))
                            self._send(200, {'ok': True, 'm4aPath': m4a, 'srtPath': srt})
                        except Exception as e:  # noqa
                            code = 500; self._send(500, {'ok': False, 'detail': str(e)[:260]})
                elif path == '/api/custom/import':
                    import local_import
                    body = self._read_json(limit=32768) or {}
                    try:
                        jid, _ = local_import.start_import(str(body.get('url') or ''))
                        self._send(200, {'ok': True, 'jobId': jid})
                    except ValueError as e:
                        code = 400; self._send(400, {'ok': False, 'detail': str(e)})
                elif path == '/api/custom/import_finish_asr':
                    import local_import
                    body = self._read_json(limit=32_000_000) or {}
                    ok, msg = local_import.finish_asr(str(body.get('jobId') or ''), body.get('tokens') or [])
                    if ok:
                        self._send(200, {'ok': True})
                    else:
                        code = 400; self._send(400, {'ok': False, 'detail': msg})
                elif path == '/api/local/llm_config':
                    body = self._read_json(limit=16384) or {}
                    if 'base' in body:
                        LLM['base'] = str(body.get('base') or '').strip().rstrip('/')
                    if 'key' in body:
                        k = str(body.get('key') or '').strip()
                        if '*' not in k or not LLM.get('key'):
                            LLM['key'] = k
                    if 'model' in body and str(body.get('model') or '').strip():
                        LLM['model'] = str(body.get('model') or '').strip()
                    try:
                        save_llm_config()
                    except Exception as e:  # noqa
                        log('[llm] 保存配置失败：', e)
                    self._send(200, {'ok': True, 'llm': llm_status()})
                elif path == '/api/local/llm_test':
                    body = self._read_json(limit=16384) or {}
                    # 支持传入临时配置测试连接，不写入持久化
                    saved = dict(LLM)
                    try:
                        if body.get('base'):
                            LLM['base'] = str(body['base']).strip().rstrip('/')
                        if body.get('key') and '*' not in str(body['key']):
                            LLM['key'] = str(body['key']).strip()
                        if body.get('model'):
                            LLM['model'] = str(body['model']).strip()
                        if not llm_ready():
                            code = 400; self._send(400, {'ok': False, 'error': 'llm_not_configured', 'detail': '请填写接口地址（本机 Ollama 地址如 http://127.0.0.1:11434/v1 免 Key）'})
                        else:
                            text, ms, model, usage = llm_complete('请只回复两个字：正常', 'word', timeout=60, max_tokens=30,
                                                                  system_prompt='你是连通性测试助手，按要求简短回复。')
                            self._send(200, {'ok': True, 'ms': ms, 'model': model, 'text': text[:120]})
                    except Exception as e:  # noqa
                        code = 502; self._send(502, {'ok': False, 'error': 'llm_test_failed', 'detail': str(e)[:240]})
                    finally:
                        LLM.update(saved)
                elif path == '/api/soe/evaluate':
                    import base64
                    import soe_client
                    body = self._read_json(limit=24_000_000)
                    if not isinstance(body, dict):
                        code = 400; self._send(400, {'ok': False, 'error': 'bad_json', 'detail': '请求体需为 JSON 对象'})
                    else:
                        cfg_soe = soe_client.load_config(soe_config_dir())
                        if not (cfg_soe.get('appId') and cfg_soe.get('secretId') and cfg_soe.get('secretKey')):
                            code = 503; self._send(503, {'ok': False, 'error': 'soe_not_configured', 'detail': '服务端尚未配置腾讯云口语评测密钥'})
                        elif not cfg_soe.get('enabled', True):
                            code = 503; self._send(503, {'ok': False, 'error': 'soe_disabled', 'detail': '服务端已停用腾讯云口语评测'})
                        else:
                            ref_text = str(body.get('refText') or '').strip()
                            try:
                                b64 = str(body.get('audioBase64') or '').strip()
                                if not b64:
                                    raise ValueError('缺少音频数据')
                                pcm = soe_client.pcm_from_wav_bytes(base64.b64decode(b64))
                                res = soe_client.evaluate_pcm(pcm, ref_text, cfg_soe, timeout=45)
                                code = 200
                                self._send(200, res)
                            except Exception as e:  # noqa
                                code = 502
                                log('SOE eval failed: %s' % str(e)[:180])
                                self._send(502, {'ok': False, 'error': 'soe_eval_failed', 'detail': str(e)[:260]})
                elif path == '/api/local/soe_config':
                    import soe_client
                    body = self._read_json(limit=16384) or {}
                    cfg_pub = soe_client.update_config(LOCAL_DATA_DIR, body)
                    self._send(200, {'ok': True, 'config': cfg_pub})
                elif path == '/api/local/soe_evaluate':
                    import base64
                    import soe_client
                    body = self._read_json(limit=24_000_000) or {}
                    cfg_soe = soe_client.load_config(LOCAL_DATA_DIR)
                    if not (cfg_soe.get('appId') and cfg_soe.get('secretId') and cfg_soe.get('secretKey')):
                        code = 503
                        self._send(503, {'ok': False, 'error': 'soe_not_configured', 'detail': '尚未配置腾讯云口语评测密钥，请在设置页填写'})
                    else:
                        ref_text = str(body.get('refText') or '').strip()
                        try:
                            if body.get('audioPath'):
                                pcm = soe_client.pcm_from_file(str(body['audioPath']))
                            elif body.get('audioBase64'):
                                pcm = soe_client.pcm_from_wav_bytes(base64.b64decode(body['audioBase64']))
                            else:
                                raise ValueError('请提供录音文件路径或 WAV 音频数据')
                            res = soe_client.evaluate_pcm(pcm, ref_text, cfg_soe, timeout=45)
                            self._send(200, res)
                        except Exception as e:  # noqa
                            code = 502
                            self._send(502, {'ok': False, 'error': 'soe_eval_failed', 'detail': str(e)[:260]})
                elif path == '/api/local/repair_captions':
                    import local_import
                    body = self._read_json(limit=16384) or {}
                    vid = str(body.get('id') or '').strip()
                    v = STATE['videos'].get(vid)
                    if not v:
                        code = 404; self._send(404, {'ok': False, 'detail': '课程不存在'})
                    else:
                        ap = find_local_media(vid) or ''
                        url_c = v.get('customUrl') or ''
                        is_b = (v.get('audioSource') == 'bilibili')
                        jid = local_import.start_repair(vid, v, ap, is_b, url_c)
                        self._send(200, {'ok': True, 'jobId': jid})
                elif path == '/api/local/translate_zh':
                    import zh_translate
                    body = self._read_json(limit=16384) or {}
                    vid = str(body.get('id') or '').strip()
                    v = STATE['videos'].get(vid)
                    if not v:
                        code = 404; self._send(404, {'ok': False, 'detail': '课程不存在'})
                    else:
                        raw_pri = body.get('priorityTexts')
                        pri_texts = [str(x)[:400] for x in raw_pri[:40] if isinstance(x, str)] if isinstance(raw_pri, list) else None
                        zh_translate.apply_cached_zh(v, LOCAL_DATA_DIR)
                        started = zh_translate.translate_course(
                            v, LOCAL_DATA_DIR, persist_cb=persist_local_custom_courses,
                            force=bool(body.get('force')), model_pref=str(body.get('model') or ''),
                            priority_texts=pri_texts)
                        self._send(200, {'ok': True, 'started': started, 'progress': zh_translate.course_zh_progress(v)})
                elif path == '/api/local/prepare_video':
                    body = self._read_json(limit=16384) or {}
                    vid = str(body.get('id') or '').strip()
                    if not vid or not re.match(r'^[A-Za-z0-9_-]+$', vid):
                        code = 400; self._send(400, {'ok': False, 'detail': '非法课程 ID'})
                    else:
                        try:
                            prepare_local_video(vid)
                            self._send(200, {'ok': True, 'url': '/api/video_file/' + vid})
                        except Exception as e:  # noqa
                            code = 502; self._send(502, {'ok': False, 'error': 'video_unavailable', 'detail': str(e)[:280]})
            elif path == '/api/srs':
                body = self._read_json(limit=16_000_000)
                if not isinstance(body, dict):
                    code = 400; self._send(400, {'ok': False, 'detail': '请求体需为 JSON 对象'})
                else:
                    items = body.get('items') if isinstance(body.get('items'), list) else []
                    merged = _get_srs_store().merge(items, body.get('removeIds') or [])
                    self._send(200, {'ok': True, 'items': merged, 'serverTime': time.time()})
            elif path == '/api/srs/rate':
                body = self._read_json(limit=65536) or {}
                cid = str(body.get('id') or '').strip()
                try:
                    updated = _get_srs_store().rate(cid, int(body.get('rating') or 3), body.get('card'), origin=str(body.get('originDevice') or 'tv'))
                except ValueError as e:
                    updated = None
                if updated is None:
                    code = 400; self._send(400, {'ok': False, 'detail': '卡片不存在或评分参数错误'})
                else:
                    self._send(200, {'ok': True, 'item': updated})
            elif path == '/api/video-sync/push':
                body = self._read_json(limit=40_000_000)
                if not isinstance(body, dict):
                    code = 400; self._send(400, {'ok': False, 'detail': '请求体需为有效 JSON 对象（上限 40MB）'})
                else:
                    try:
                        summary = _get_video_sync_store().push(
                            raw_md5=body.get('md5'),
                            video=body.get('video') or {},
                            ai_lessons=body.get('aiLessons') if isinstance(body.get('aiLessons'), list) else [],
                            mind_map=body.get('mindMap') if isinstance(body.get('mindMap'), dict) else None,
                            source_device=str(body.get('sourceDevice') or 'mac'),
                        )
                        self._send(200, {'ok': True, 'summary': summary})
                    except ValueError as e:
                        code = 400; self._send(400, {'ok': False, 'detail': str(e)[:260]})
            elif path == '/api/video-sync/audio':
                q = urllib.parse.parse_qs(u.query or '')
                md5 = (q.get('md5') or [''])[0].strip().lower()
                try:
                    clen = int(self.headers.get('Content-Length') or '0')
                except Exception:
                    clen = 0
                try:
                    summary = _get_video_sync_store().save_audio(md5, self.rfile, clen)
                    self._send(200, {'ok': True, 'summary': summary})
                except ValueError as e:
                    code = 400; self._send(400, {'ok': False, 'detail': str(e)[:260]})
            elif path == '/api/ai':
                body = self._read_json(limit=262144)
                if not isinstance(body, dict):
                    code = 400; self._send(400, {'ok': False, 'error': 'bad_json', 'detail': '请求体需为 JSON 对象（≤ 256KB）'})
                else:
                    kind = str(body.get('kind') or 'sent').strip().lower()
                    prompt = str(body.get('prompt') or '').strip()
                    max_p = 24000 if kind == 'custom' else 6000
                    sys_p = str(body.get('systemPrompt') or '').strip()[:8000] or None
                    try:
                        mt = int(body.get('maxTokens') or 0)
                    except Exception:
                        mt = 0
                    if kind not in ('word', 'sent', 'deep', 'custom'):
                        code = 400; self._send(400, {'ok': False, 'error': 'bad_kind', 'detail': 'kind 需为 word / sent / deep / custom'})
                    elif not prompt:
                        code = 400; self._send(400, {'ok': False, 'error': 'empty_prompt', 'detail': 'prompt 不能为空'})
                    elif len(prompt) > max_p:
                        code = 413; self._send(413, {'ok': False, 'error': 'prompt_too_long', 'detail': 'prompt 超过 %d 字' % max_p})
                    elif not llm_ready():
                        code = 503
                        self._send(503, {'ok': False, 'error': 'llm_not_configured',
                                         'detail': '尚未配置大模型接口，请在设置中选择 Ollama 或 DeepSeek，或使用本地解析模板',
                                         'llm': llm_status()})
                    else:
                        try:
                            timeout_llm = 150 if kind in ('deep', 'custom') else 45
                            max_tok = min(4000, max(200, mt)) if mt else (1800 if kind == 'deep' else (2200 if kind == 'custom' else 900))
                            text, ms, model, usage = llm_complete(prompt, kind, timeout=timeout_llm,
                                                                 max_tokens=max_tok, system_prompt=sys_p)
                            if not text:
                                raise RuntimeError('upstream returned empty content')
                            code = 200
                            self._send(200, {'ok': True, 'source': 'llm', 'kind': kind, 'model': model,
                                             'text': text, 'ms': ms, 'usage': usage, 'llmChars': len(text)})
                            log('[llm] %s ok model=%s chars=%d %dms' % (kind, model, len(text), ms))
                        except urllib.error.HTTPError as e:
                            code = 502
                            detail = 'upstream HTTP %s' % e.code
                            try:
                                detail += ' ' + e.read(200).decode('utf-8', 'replace')
                            except Exception:
                                pass
                            self._send(502, {'ok': False, 'error': 'llm_upstream_error', 'detail': detail[:260]})
                            log('[llm] %s 上游 HTTP %s (%dms)' % (kind, e.code, int((time.time() - t0) * 1000)))
                        except Exception as e:  # noqa
                            code = 502
                            detail = ('%s: %s' % (type(e).__name__, e))[:240]
                            self._send(502, {'ok': False, 'error': 'llm_upstream_error', 'detail': detail})
                            log('[llm] %s 调用失败 (%dms): %s' % (kind, int((time.time() - t0) * 1000), detail))
            else:
                code = 404; self._send(404, {'ok': False, 'error': 'not found'})
        except Exception as e:  # noqa
            code = 500
            log('ERROR POST', path, repr(e))
            try:
                self._send(500, {'ok': False, 'error': str(e)[:200]})
            except Exception:
                pass
        finally:
            log('POST %-29s %d %4dms' % (path[:29], code, (time.time() - t0) * 1000))


def _watch_parent_process(ppid):
    """kqueue EVFILT_PROC + NOTE_EXIT：App 退出/崩溃/被强杀时，内嵌引擎自动结束，不残留孤儿进程。"""
    if sys.platform != 'darwin':
        return
    import select
    try:
        os.kill(ppid, 0)
    except OSError:
        os._exit(0)
    try:
        kq = select.kqueue()
        ev = select.kevent(ppid, select.KQ_FILTER_PROC, select.KQ_EV_ADD, select.KQ_NOTE_EXIT)
        kq.control([ev], 0, 0)
        while True:
            if kq.control(None, 1, 3600):
                os._exit(0)
    except Exception:  # noqa
        pass


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--host', default='0.0.0.0')
    ap.add_argument('--port', type=int, default=8765)
    ap.add_argument('--cache', default='/tmp/shadowing_online_cache')
    ap.add_argument('--discovery-port', type=int, default=DISCOVERY_PORT, help='UDP 服务发现端口（默认 8766）')
    ap.add_argument('--no-warm', action='store_true', help='不预热（仅供离线调试）')
    ap.add_argument('--local-mac', action='store_true', help='Mac App 内嵌本机独立引擎模式（仅监听 127.0.0.1）')
    ap.add_argument('--local-data-dir', default='', help='本机引擎可写数据目录（自定义课程/音频缓存/deno缓存）')
    ap.add_argument('--no-discovery', action='store_true', help='不启动 UDP 局域网服务发现')
    ap.add_argument('--parent-pid', type=int, default=0, help='本机模式下父进程 PID（父进程退出时本地引擎自动退出）')
    ap.add_argument('--llm-base', default=None, help='OpenAI 兼容 API 基址（默认取环境变量 LLM_BASE_URL）')
    ap.add_argument('--llm-key', default=None, help='LLM API Key（默认取环境变量 LLM_API_KEY；不写日志）')
    ap.add_argument('--llm-model', default=None, help='LLM 模型名（默认取环境变量 LLM_MODEL）')
    args = ap.parse_args()
    try:
        import signal
        signal.signal(signal.SIGHUP, _reload_bili_map)
    except Exception:  # noqa
        pass
    global LOCAL_MAC, LOCAL_DATA_DIR
    if args.local_mac:
        LOCAL_MAC = True
        LOCAL_DATA_DIR = os.path.abspath(args.local_data_dir or args.cache)
        for sub in ('media', 'subs', 'deno_cache'):
            os.makedirs(os.path.join(LOCAL_DATA_DIR, sub), exist_ok=True)
        os.environ['DENO_DIR'] = os.path.join(LOCAL_DATA_DIR, 'deno_cache')
        os.environ['DENO_NO_UPDATE_CHECK'] = '1'
        os.environ['PYTHONDONTWRITEBYTECODE'] = '1'
        import local_import, local_video, whisper_local, zh_translate
        load_llm_config()
        local_import.WHISPER_CFG = {'asr_runtime_dir': whisper_local.runtime_dir()}
        local_import.init({
            'F': F,
            'media_dir': os.path.join(LOCAL_DATA_DIR, 'media'),
            'subs_dir': os.path.join(LOCAL_DATA_DIR, 'subs'),
            'asr_runtime_dir': whisper_local.runtime_dir(),
            'on_course_ready': register_local_custom_course,
            'on_after_custom_ready': lambda v: zh_translate.translate_course(
                v, LOCAL_DATA_DIR, persist_cb=persist_local_custom_courses),
            'on_local_video_asr_ready': lambda jid, v, ctx: local_video.finalize_local_video_course(
                sys.modules[__name__], jid, v, ctx),
        })
        STATE['corpusMode'] = 'local-mac'
        threading.Thread(target=_post_start_local_enhance, daemon=True, name='local-post-start').start()
        if args.parent_pid > 1:
            threading.Thread(target=_watch_parent_process, args=(args.parent_pid,), daemon=True).start()
    STATE['cache'] = args.cache
    check_youtube(force=True)
    if args.llm_base is not None: LLM['base'] = args.llm_base.strip().rstrip('/')
    if args.llm_key is not None: LLM['key'] = args.llm_key.strip()
    if args.llm_model is not None: LLM['model'] = args.llm_model.strip() or LLM['model']
    if args.no_warm:
        STATE['building'] = False; STATE['ready'].set()
    else:
        threading.Thread(target=warm_up, args=(args.cache,), daemon=True).start()
    if not args.no_discovery and not args.local_mac:
        start_discovery(args.discovery_port, args.port)
    srv = ThreadingHTTPServer((args.host, args.port), Handler)
    srv.daemon_threads = True
    log('shadowing-online v%s listening on http://%s:%d (cache=%s, lan=%s, llm=%s model=%s)' % (
        SERVER_VERSION, args.host, args.port, args.cache, ','.join(lan_ips()),
        'configured' if llm_ready() else 'not-configured', LLM['model']))
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


def _post_start_local_enhance():
    """本机引擎启动后后台增强：① 自动修复 v1.5 旧管线导入的字幕错位课程（不重下音频）；② 补齐自定义课中文字幕；③ 无配置时探测 Ollama。"""
    import time as _t
    STATE['ready'].wait(timeout=60)
    _t.sleep(1.5)
    # Ollama 默认探测（仅当用户未保存过配置且环境变量未指定 LLM 时）
    try:
        import zh_translate
        if not LLM.get('base') and not os.environ.get('LLM_BASE_URL'):
            models = zh_translate.list_ollama_models('http://127.0.0.1:11434/v1')
            if models:
                chats = [m for m in models if 'mt' not in m.lower() and 'embed' not in m.lower()] or list(models)
                chosen = 'qwen2.5:14b' if 'qwen2.5:14b' in chats else (chats[0] if chats else 'qwen2.5:14b')
                LLM['base'] = 'http://127.0.0.1:11434/v1'
                LLM['model'] = chosen
                log('[llm] 自动发现本机 Ollama，默认启用 %s（可在设置页修改）' % chosen)
    except Exception as e:  # noqa
        log('[llm] Ollama 探测跳过：', e)

    import local_import, local_video, zh_translate
    try:
        local_video.resume_pending_enrichments(sys.modules[__name__])
    except Exception as e:  # noqa
        log('[local_video] 恢复后台补齐异常：', e)
    try:
        for vid in list(CUSTOM_IDS):
            v = STATE['videos'].get(vid)
            if not isinstance(v, dict) or v.get('captionVersion') == 2 or v.get('sourceType') == 'local_video':
                continue
            ap = find_local_media(vid) or ''
            if not ap or not os.path.isfile(ap):
                continue
            is_b = (v.get('audioSource') == 'bilibili') or vid.startswith('imp_BV')
            log('[local] 后台自动重校旧版字幕：%s' % vid)
            try:
                local_import.repair_sync(vid, v, ap, is_b, v.get('customUrl') or '')
            except Exception as e:  # noqa
                log('[local] 自动重校失败 %s：%s' % (vid, str(e)[:200]))
    except Exception as e:  # noqa
        log('[local] 字幕自动升级异常：', e)

    # 依次补齐自定义课程的中文字幕（本机 Ollama，避免并发压满显存）
    try:
        for vid in list(CUSTOM_IDS):
            v = STATE['videos'].get(vid)
            if not isinstance(v, dict):
                continue
            prog = zh_translate.course_zh_progress(v)
            if prog['total'] and prog['done'] >= prog['total']:
                continue
            zh_translate.translate_course(v, LOCAL_DATA_DIR, persist_cb=persist_local_custom_courses)
            for _ in range(600):
                _t.sleep(1.0)
                if not zh_translate.course_zh_progress(v)['running']:
                    break
    except Exception as e:  # noqa
        log('[zh] 后台中文字幕生成异常：', e)


if __name__ == '__main__':
    main()
