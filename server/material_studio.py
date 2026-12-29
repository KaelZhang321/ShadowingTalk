#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""ShadowingTalk 学习素材工作室（v1.8.0 新增）。

提供四组能力（本机 Mac 内嵌引擎与远端在线服务端通用，本机专用能力按环境开启）：
1. 学习素材重新生成：内置算法重切 / 本地 Whisper 模型转写 / 大模型语义断句（本地 Ollama 或远端大模型），
   以及中文字幕（本地 Ollama 或远端大模型）与 AI 精讲学习卡的生成；
2. 双位置缓存：缓存到本机（客户端缓存 + 本机引擎持久化）与缓存到服务器持久覆盖库（course_overrides.json，
   重启自动加载，电视端同步生效），并支持把成果推送到另一台远端服务器；
3. 服务端预取：后台把课程音频落地到服务端本地 media 目录（B站与 YouTube 均支持）并补齐中文字幕；
4. 课程覆盖库的加载、校验、原子写盘与查询。
"""
import copy
import glob
import json
import os
import re
import threading
import time
import urllib.request
import uuid

JOBS = {}
JOBS_LOCK = threading.Lock()
OVERRIDES = {'ids': set(), 'loaded': False}
OVERRIDES_LOCK = threading.Lock()


# ------------------------------------------------------------------ 基础工具

def log(*a):
    print(time.strftime('[%H:%M:%S]'), '[studio]', *a, flush=True)


def _public_job(j):
    return {k: copy.deepcopy(v) for k, v in j.items() if not k.startswith('_')}


def get_job(job_id):
    with JOBS_LOCK:
        j = JOBS.get(job_id)
        return _public_job(j) if j else None


def _set(job_id, **kw):
    with JOBS_LOCK:
        j = JOBS.get(job_id)
        if j is not None:
            j.update(kw)
            j['updatedAt'] = time.time()


def _new_job(kind, vid, title):
    jid = uuid.uuid4().hex[:12]
    now = time.time()
    job = {
        'jobId': jid, 'kind': kind, 'videoId': vid, 'title': title or vid,
        'status': 'running', 'stage': '准备中', 'progress': 0.02,
        'message': '任务已提交…', 'steps': [], 'stats': {},
        'cachedLocal': False, 'cachedServer': False, 'pushedRemote': '',
        'createdAt': now, 'updatedAt': now,
    }
    with JOBS_LOCK:
        if len(JOBS) > 120:
            for old in sorted(JOBS.keys(), key=lambda k: JOBS[k]['updatedAt'])[:40]:
                if JOBS[old]['status'] != 'running':
                    JOBS.pop(old, None)
        JOBS[jid] = job
    return jid


def _step(job_id, name, status, detail=''):
    with JOBS_LOCK:
        j = JOBS.get(job_id)
        if j is None:
            return
        steps = [s for s in j.get('steps') or [] if s.get('name') != name]
        steps.append({'name': name, 'status': status, 'detail': detail[:200]})
        j['steps'] = steps[-12:]


# ------------------------------------------------------------------ 课程覆盖持久化

def _overrides_file(app_ref):
    if app_ref.LOCAL_MAC and app_ref.LOCAL_DATA_DIR:
        return os.path.join(app_ref.LOCAL_DATA_DIR, 'course_overrides.json')
    d = app_ref.STATE.get('cache') or '/tmp/shadowing_online_cache'
    os.makedirs(d, exist_ok=True)
    return os.path.join(d, 'course_overrides.json')


def validate_and_sanitize_course(v_in, F):
    if not isinstance(v_in, dict):
        raise ValueError('课程数据必须是 JSON 对象')
    vid = str(v_in.get('id') or v_in.get('videoId') or '').strip()
    if not re.match(r'^[A-Za-z0-9_-]{1,64}$', vid):
        raise ValueError('课程 ID 非法')
    secs_in = v_in.get('sections')
    if not isinstance(secs_in, list) or not secs_in:
        raise ValueError('课程必须包含至少一个小节 sections')
    v = copy.deepcopy(v_in)
    v['id'] = vid
    v['videoId'] = vid
    clean_secs = []
    all_sents_ok = 0
    # 以传入数组顺序为准重排小节编号（重生成器与客户端传来的顺序均已按时间有序）
    ordered = list(secs_in)
    for n_idx, sec in enumerate(ordered, start=1):
        if not isinstance(sec, dict):
            raise ValueError('小节格式不正确')
        sents_in = sec.get('sentences') or []
        clean_sents = []
        last_end = 0
        for s in sorted(sents_in, key=lambda x: int(x.get('startMs') or 0)):
            if not isinstance(s, dict):
                continue
            txt = str(s.get('text') or '').strip()
            if not txt:
                continue
            st = max(0, int(s.get('startMs') or 0))
            en = int(s.get('endMs') or 0)
            if en <= st:
                en = st + max(600, min(8000, len(txt) * 65))
            if en <= st:
                continue
            dur = en - st
            raw_words = s.get('words') or []
            words = []
            for w in raw_words:
                if isinstance(w, dict) and w.get('w') is not None:
                    words.append({'w': str(w['w']), 't': max(0, min(dur - 20, int(w.get('t') or 0)))})
            if len(words) != len(txt.split()):
                words = _interpolate_words(txt, dur)
            # 词相对时间单调
            prev_t = 0
            for w in words:
                w['t'] = max(prev_t, min(dur - 20, int(w['t'])))
                prev_t = w['t']
            clean_sents.append({
                'text': txt, 'startMs': st, 'endMs': en, 'durMs': dur,
                'words': words,
                'changes': s.get('changes') if isinstance(s.get('changes'), list) else F.detect_changes(words),
                'chunks': s.get('chunks') if isinstance(s.get('chunks'), list) else F.extract_chunks(txt),
                'zh': str(s.get('zh') or ''),
            })
        if not clean_sents:
            continue
        all_sents_ok += len(clean_sents)
        st0 = clean_sents[0]['startMs']
        en0 = max(st0 + 500, clean_sents[-1]['endMs'])
        d = dict(sec)
        d.update({
            'id': f'{vid}-{n_idx:02d}', 'n': n_idx,
            'startMs': st0, 'endMs': en0,
            'startLabel': F.fmt_mmss(st0), 'endLabel': F.fmt_mmss(en0),
            'durationSec': round((en0 - st0) / 1000.0, 1),
            'sentenceCount': len(clean_sents),
            'sentences': clean_sents,
        })
        clean_secs.append(d)
    if all_sents_ok < 1 or not clean_secs:
        raise ValueError('课程没有有效的逐句字幕正文')
    v['sections'] = clean_secs
    v['restSections'] = []
    v['totalSentences'] = all_sents_ok
    v['totalSections'] = len(clean_secs)
    return v


def _interpolate_words(txt, dur):
    parts = txt.split()
    if not parts:
        return []
    weights = [max(1, len(re.sub(r'[^A-Za-z0-9]', '', w))) for w in parts]
    tot = sum(weights)
    acc, out = 0, []
    span = max(100, dur - 220)
    for w, wt in zip(parts, weights):
        out.append({'w': w, 't': int(120 + span * (acc / tot))})
        acc += wt
    return out


def STATE_SNAPSHOT_FALLBACK(app_ref, vid):
    try:
        v = app_ref.STATE['videos'].get(vid)
        return json.loads(json.dumps(v, ensure_ascii=False)) if v else None
    except Exception:
        return None


def save_course_override(app_ref, v_in):
    v = validate_and_sanitize_course(v_in, app_ref.F)
    vid = v['id']
    known = vid in app_ref.VIDEO_IDS or vid in app_ref.STATE['videos']
    if not known:
        raise ValueError('课程 %s 不在目录中，拒绝写入覆盖库' % vid)
    with OVERRIDES_LOCK:
        fp = _overrides_file(app_ref)
        items = {}
        if os.path.isfile(fp):
            try:
                with open(fp, 'r', encoding='utf-8') as _f:
                    items = (json.load(_f) or {}).get('items') or {}
            except Exception:
                items = {}
        # 覆盖前自动快照到用户主目录持久目录（即使服务端 cache 在 /tmp 重启清理也不丢原版字幕/精讲）
        try:
            prev = items.get(vid) or STATE_SNAPSHOT_FALLBACK(app_ref, vid)
            if prev:
                bdir = os.path.join(os.path.expanduser('~'), '.parrot_shadowing', 'course_backups', vid)
                os.makedirs(bdir, exist_ok=True)
                bp = os.path.join(bdir, time.strftime('%Y%m%d_%H%M%S') + '.json')
                if not os.path.exists(bp):
                    with open(bp, 'w', encoding='utf-8') as bf:
                        json.dump({'savedAt': time.time(), 'course': prev}, bf, ensure_ascii=False, separators=(',', ':'))
                old_files = sorted(glob.glob(os.path.join(bdir, '*.json')), key=os.path.getmtime)
                while len(old_files) > 6:
                    victim = old_files.pop(0)
                    try:
                        os.remove(victim)
                    except OSError:
                        break
        except Exception as be:  # noqa
            log('覆盖前自动备份跳过：', str(be)[:120])
        items[vid] = v
        os.makedirs(os.path.dirname(fp), exist_ok=True)
        tmp = fp + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            json.dump({'items': items}, f, ensure_ascii=False, separators=(',', ':'))
        os.replace(tmp, fp)
        OVERRIDES['ids'].add(vid)
    # 内存立即生效
    app_ref.STATE['videos'][vid] = v
    log('课程覆盖已持久化：%s（%d 节 / %d 句）→ %s' % (vid, v['totalSections'], v['totalSentences'], fp))
    return v


def load_course_overrides(app_ref):
    fp = _overrides_file(app_ref)
    if not os.path.isfile(fp):
        OVERRIDES['loaded'] = True
        return 0
    try:
        with open(fp, 'r', encoding='utf-8') as _f:
                data = json.load(_f) or {}
        items = data.get('items') or {}
        n = 0
        for vid, v in items.items():
            if vid not in app_ref.STATE['videos'] and vid not in app_ref.VIDEO_IDS:
                continue
            if not isinstance(v, dict) or not v.get('sections'):
                continue
            app_ref.STATE['videos'][vid] = v
            with OVERRIDES_LOCK:
                OVERRIDES['ids'].add(vid)
            n += 1
        if n:
            log('已加载课程持久化覆盖：%d 门' % n)
        return n
    except Exception as e:  # noqa
        log('读取课程覆盖库失败：', e)
        return 0


# ------------------------------------------------------------------ 模型与 LLM 通道

def models_catalog(app_ref):
    import zh_translate
    ollama_models = []
    try:
        ollama_models = zh_translate.list_ollama_models('http://127.0.0.1:11434/v1') or []
    except Exception:
        ollama_models = []
    whisper_info = {}
    try:
        import whisper_local
        st = whisper_local.status()
        whisper_info = {
            'runtimeReady': bool(st.get('runtimeReady')),
            'modelReady': bool(st.get('modelReady')),
            'modelName': st.get('modelName') or 'faster-whisper-medium',
        }
    except Exception:
        whisper_info = {'runtimeReady': False, 'modelReady': False, 'modelName': 'faster-whisper-medium'}
    llm_st = app_ref.llm_status()
    return {
        'ok': True,
        'version': app_ref.SERVER_VERSION,
        'localEngine': bool(app_ref.LOCAL_MAC),
        'ollamaModels': ollama_models,
        'whisper': whisper_info,
        'llm': llm_st,
        'engines': [
            {'id': 'segment', 'title': '内置算法重切（推荐）', 'subtitle': '重拉官方 CC 字幕与 ASR 词级时间，新分句算法修复 0.8s 碎段', 'localOnly': False},
            {'id': 'whisper', 'title': '本地 Whisper 模型识别', 'subtitle': '本机 faster-whisper 离线语音识别，重出英文字幕与逐词时间', 'localOnly': True},
            {'id': 'llm', 'title': '大模型语义断句精修', 'subtitle': '选本地 Ollama 或远端大模型理解语义断句，时间轴仍取真实词级时间', 'localOnly': False},
        ],
    }


def _chat_openai(cfg, system_prompt, user_prompt, timeout=120, max_tokens=2000):
    """使用独立 cfg 调 OpenAI 兼容接口（绝不修改全局 LLM dict，线程安全，Key 不写日志）。"""
    base = (cfg.get('base') or '').rstrip('/')
    if not base:
        raise RuntimeError('模型接口地址为空')
    is_local = base.startswith('http://127.0.0.1') or base.startswith('http://localhost')
    payload = {
        'model': cfg.get('model') or 'qwen2.5:14b',
        'messages': [
            {'role': 'system', 'content': system_prompt},
            {'role': 'user', 'content': user_prompt},
        ],
        'temperature': 0.2,
        'max_tokens': max_tokens,
        'stream': False,
    }
    if is_local:
        payload['think'] = False
    headers = {'Content-Type': 'application/json', 'Accept': 'application/json'}
    if cfg.get('key'):
        headers['Authorization'] = 'Bearer ' + cfg['key']
    req = urllib.request.Request(base + '/chat/completions',
                                 data=json.dumps(payload, ensure_ascii=False).encode('utf-8'),
                                 method='POST', headers=headers)
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({})) if is_local else urllib.request.build_opener()
    with opener.open(req, timeout=timeout) as r:
        obj = json.loads(r.read().decode('utf-8', 'replace'))
    if isinstance(obj, dict) and obj.get('error'):
        raise RuntimeError('模型接口返回错误：' + str(obj.get('error'))[:160])
    text = str(obj['choices'][0]['message']['content'] or '')
    text = re.sub(r'<think>[\s\S]*?</think>', '', text).strip()
    return text, str(obj.get('model') or cfg.get('model') or '')


def resolve_llm_cfg(app_ref, body, for_zh=False):
    """根据 modelSource 解析出独立 LLM cfg 或本机 Ollama 标识，返回 (mode, cfg, model_label)。
    mode: 'ollama'（走 zh_translate 本机 Ollama 通道）或 'openai'（走 _chat_openai 独立 cfg）。
    """
    import zh_translate
    src = str(body.get('modelSource') or '').strip()
    model = str(body.get('model') or '').strip()
    base_override = str(body.get('llmBase') or '').strip().rstrip('/')
    key_override = str(body.get('llmKey') or '').strip()

    if src == 'local_ollama' or (not src and for_zh and not base_override):
        if for_zh:
            models = zh_translate.list_ollama_models('http://127.0.0.1:11434/v1') or []
            pref = str(body.get('zhModel') or '').strip() or model
            chosen = pref if pref and (not models or pref in models) else ''
            if not chosen:
                chosen = 'hy-mt2:latest' if 'hy-mt2:latest' in models else (next((m for m in models if 'hy-mt2' in m.lower()), '') or (models[0] if models else 'hy-mt2:latest'))
            return 'ollama', 'http://127.0.0.1:11434/v1', chosen
        models = zh_translate.list_ollama_models('http://127.0.0.1:11434/v1') or []
        chosen = model if model and (not models or model in models) else (model or 'qwen2.5:14b')
        if models and chosen not in models:
            chosen = next((m for m in models if m.startswith(chosen)), models[0])
        return 'ollama', 'http://127.0.0.1:11434/v1', chosen

    # remote_llm 或自定义 base
    base = base_override or (app_ref.LLM.get('base') or '')
    mdl = model or (app_ref.LLM.get('model') if base == app_ref.LLM.get('base') else '') or 'deepseek-chat'
    key = key_override if key_override else (app_ref.LLM.get('key') if base == app_ref.LLM.get('base') else '')
    if not base:
        raise ValueError('尚未配置远端大模型接口：请在设置中配置 DeepSeek/OpenAI 兼容接口，或在弹窗中填写 Base URL 与 API Key')
    is_local = base.startswith('http://127.0.0.1') or base.startswith('http://localhost')
    if not key and not is_local:
        raise ValueError('远端大模型需要 API Key：请填写 Key 或在设置中保存已生效的密钥')
    return 'openai', {'base': base, 'key': key or 'ollama-local', 'model': mdl}, mdl


def _run_llm_chat(mode, cfg_or_base, system_prompt, user_prompt, model_label, timeout=120, max_tokens=2000):
    if mode == 'ollama':
        import zh_translate
        raw = zh_translate._chat_ollama(cfg_or_base, model_label, system_prompt, user_prompt,
                                        timeout=timeout, max_tokens=max_tokens)
        return raw, model_label
    return _chat_openai(cfg_or_base, system_prompt, user_prompt, timeout=timeout, max_tokens=max_tokens)


def _translate_batch(texts, mode, cfg_or_base, model_label):
    import zh_translate
    n = len(texts)
    if not n:
        return [], model_label
    prompt = '\n'.join('[%d] %s' % (i + 1, t.replace('\n', ' ')) for i, t in enumerate(texts))
    sys_p = '你是专业英中字幕翻译模型。只输出带 [编号] 的中文译文行，一行对应一句，不要解释、不要英文原文。'
    parsed_map = {}
    try:
        raw, _ = _run_llm_chat(mode, cfg_or_base, sys_p, prompt, model_label, timeout=120, max_tokens=2200)
        parsed_map = zh_translate._parse_tagged(raw, n)
    except Exception:
        pass
    out = [''] * n
    for i in range(n):
        if i in parsed_map:
            out[i] = parsed_map[i]
            continue
        try:
            raw, _ = _run_llm_chat(mode, cfg_or_base, '你是专业英中字幕翻译模型，只输出中文译文，不要编号、不要解释。',
                                   '请把这句话翻译成简体中文：' + texts[i], model_label, timeout=60, max_tokens=300)
            raw = re.sub(r'^\s*(?:译文|翻译|\[\d+\])[:：]?\s*', '', raw.strip())
            out[i] = raw.splitlines()[0].strip() if raw else ''
        except Exception:
            out[i] = ''
    return out, model_label


# ------------------------------------------------------------------ 音频落地缓存（服务端本地）

def ensure_server_audio(app_ref, vid, on_progress=None):
    """确保服务端有可直读的音频：本机模式落盘到 media/<vid>.m4a；远端非本机模式走内存预热。"""
    if not app_ref.LOCAL_MAC:
        s = app_ref.ensure_media(vid)
        with s['cond']:
            s['cond'].wait_for(lambda: s['done'], timeout=120)
        if s.get('err'):
            raise RuntimeError('音频缓冲失败：%s' % s['err'])
        if on_progress:
            on_progress(1.0)
        return '', True

    existing = app_ref.find_local_media(vid)
    if existing:
        if on_progress:
            on_progress(1.0)
        return existing, True

    media_dir = os.path.join(app_ref.LOCAL_DATA_DIR, 'media')
    os.makedirs(media_dir, exist_ok=True)
    dest = os.path.join(media_dir, vid + '.m4a')
    tmp = dest + '.part.%d' % threading.get_ident()

    if vid in app_ref.BILI_MAP:
        m = app_ref.BILI_MAP[vid]
        last_err = ''
        for attempt in range(2):
            try:
                c = app_ref.bili_audio_url(m['bvid'], m['cid'], refresh=(attempt > 0))
                req = urllib.request.Request(c['url'], headers={
                    'User-Agent': app_ref.BILI_UA, 'Referer': app_ref.BILI_REFERER,
                })
                with urllib.request.urlopen(req, timeout=30) as r, open(tmp, 'wb') as out:
                    total = int(r.headers.get('Content-Length') or 0)
                    written = 0
                    while True:
                        chunk = r.read(262144)
                        if not chunk:
                            break
                        out.write(chunk)
                        written += len(chunk)
                        if on_progress and total:
                            on_progress(min(0.99, written / float(total)))
                if os.path.getsize(tmp) > 32768:
                    os.replace(tmp, dest)
                    app_ref.LOCAL_MEDIA[vid] = dest
                    log('%s B站音频已缓存到服务端磁盘 %.1fMB' % (vid, os.path.getsize(dest) / 1048576.0))
                    return dest, True
                last_err = '文件过小'
            except Exception as e:  # noqa
                last_err = str(e)[:160]
            finally:
                try:
                    if os.path.exists(tmp):
                        os.unlink(tmp)
                except OSError:
                    pass
        raise RuntimeError('B站音频落地失败：' + last_err)

    # YouTube：走 app.py 自带加锁的本地落盘下载（带代理环境）
    p = app_ref.ensure_local_media_download(vid)
    if on_progress:
        on_progress(1.0)
    return p, True


# ------------------------------------------------------------------ 字幕重生成

def _raw_youtube_id(v):
    vid = v.get('id') or ''
    url = str(v.get('customUrl') or '')
    m = re.search(r'(?:[?&]v=|youtu\.be/|shorts/)([A-Za-z0-9_-]{11})', url)
    if m:
        return m.group(1)
    if vid.startswith('imp_') and re.match(r'^[A-Za-z0-9_-]{11}$', vid[4:]):
        return vid[4:]
    return vid


def _meta_from_v(v):
    return {
        'id': v['id'], 'title': v.get('titleFull') or v.get('title') or v['id'],
        'channel': v.get('channel') or '', 'uploader': v.get('channel') or '',
        'duration': v.get('durationSec') or 1, 'view_count': v.get('views') or 0,
        'upload_date': v.get('uploadDate') or '',
        'thumbnail': v.get('thumbnail') or '',
        'categories': [v.get('category')] if v.get('category') else [],
        'tags': v.get('topics') or [],
        'chapters': [{'start_time': c.get('startSec', 0), 'end_time': c.get('endSec', 0), 'title': c.get('title', '')}
                     for c in (v.get('chapters') or [])],
    }


def _preserve_meta_and_zh(old_v, new_v, app_ref):
    for k in ('customLocal', 'customUrl', 'coverRemoteUrl', 'audioSource', 'customCover'):
        if k in old_v:
            new_v[k] = old_v[k]
    if str(old_v.get('thumbnail') or '').startswith('/api/cover/'):
        new_v['thumbnail'] = old_v['thumbnail']
    # 保留旧中文
    zh_map = {}
    if app_ref.LOCAL_MAC and app_ref.LOCAL_DATA_DIR:
        try:
            import zh_translate
            zh_map.update(zh_translate._load_cache(app_ref.LOCAL_DATA_DIR) or {})
        except Exception:
            pass
    for sec in old_v.get('sections') or []:
        for s in sec.get('sentences') or []:
            if (s.get('zh') or '').strip():
                zh_map[re.sub(r'\s+', ' ', s['text'].strip().lower())] = s['zh']
    for sec in new_v.get('sections') or []:
        for s in sec.get('sentences') or []:
            k = re.sub(r'\s+', ' ', s['text'].strip().lower())
            if not (s.get('zh') or '').strip() and k in zh_map:
                s['zh'] = zh_map[k]
    # 保留已有 AI 精讲卡（按句时间近似匹配不到也没关系，手动重生成会更新）
    if old_v.get('aiLessons'):
        new_v['aiLessons'] = old_v['aiLessons']
    new_v['restSections'] = []
    new_v['captionVersion'] = 2


def _run_subtitles_segment(app_ref, v, body, job_id):
    F = app_ref.F
    import subtitle_pipeline as sp
    _set(job_id, stage='重拉字幕与词级对齐', progress=0.12,
         message='正在获取官方 CC 字幕与 ASR 词级时间戳（内置算法重切）…')
    _step(job_id, 'subtitles', 'running', '获取 CC 与词级时间')
    human, asr = [], []
    fetch_err = ''
    try:
        import yt_subtitles
        work = os.path.join(app_ref.LOCAL_DATA_DIR or app_ref.STATE.get('cache') or '/tmp', 'subs', 'regen_' + job_id)
        proxy_url = os.environ.get('HTTPS_PROXY') or os.environ.get('https_proxy') or ''
        cap = yt_subtitles.fetch_youtube_captions(_raw_youtube_id(v), work, F, proxy_url=proxy_url)
        human = cap.get('human_events') or []
        asr = cap.get('asr_words') or []
    except Exception as e:  # noqa
        fetch_err = str(e)[:120]

    new_v = None
    mode_note = ''
    if len(human) >= 3:
        new_v = F.build_video(v['id'], _meta_from_v(v), human, asr, max_preview_sections=10000)
        mode_note = '官方字幕 + 新算法重切'
    if not new_v or not new_v.get('sections'):
        new_v = copy.deepcopy(v)
        _polished, nfix = sp.polish_course_timings(new_v, F)
        mode_note = '离线智能句窗修复（%d 句）' % nfix + ('；在线字幕获取失败：' + fetch_err if fetch_err else '')
    else:
        _preserve_meta_and_zh(v, new_v, app_ref)
    _set(job_id, progress=0.45, message='字幕重切完成：%d 节 / %d 句（%s）' % (new_v['totalSections'], new_v['totalSentences'], mode_note))
    _step(job_id, 'subtitles', 'done', mode_note)
    new_v['captionsKind'] = ('官方 CC · 新算法重切' if '重切' in mode_note and '离线' not in mode_note else '智能句窗优化')
    new_v['materialInfo'] = dict(v.get('materialInfo') or {}, subtitleEngine='segment',
                                 subtitleMode=mode_note, updatedAt=int(time.time()))
    return new_v


def _run_subtitles_whisper(app_ref, v, body, job_id):
    F = app_ref.F
    import subtitle_pipeline as sp
    import whisper_local
    _set(job_id, stage='准备本地音频与 Whisper 模型', progress=0.08,
         message='正在准备本机音频文件用于本地 Whisper 模型识别…')
    audio_path = app_ref.find_local_media(v['id'])
    if not audio_path:
        audio_path, _ = ensure_server_audio(app_ref, v['id'])
    _step(job_id, 'subtitles', 'running', 'Whisper 识别中')
    _set(job_id, stage='本地 Whisper 模型转写中', progress=0.20,
         message='正在运行本机 faster-whisper 模型识别英文字幕与逐词时间（离线，可能需数分钟）…')
    evs, w_asr, info = whisper_local.transcribe_words({}, F, audio_path, allow_install=True, timeout=1500)
    if not evs:
        raise RuntimeError('本地 Whisper 未识别出有效字幕')
    _set(job_id, progress=0.48, message='Whisper 识别完成，正在切分自然整句…')
    sents = sp.build_sentences(evs, w_asr, F)
    new_v = sp.assemble_video(F, v['id'], _meta_from_v(v), sents, captions_kind='本机 Whisper 识别',
                              caption_source='faster-whisper-local')
    if not new_v:
        raise RuntimeError('Whisper 字幕装配失败')
    _preserve_meta_and_zh(v, new_v, app_ref)
    _step(job_id, 'subtitles', 'done', 'faster-whisper 识别 %d 句' % new_v['totalSentences'])
    new_v['materialInfo'] = dict(v.get('materialInfo') or {}, subtitleEngine='whisper',
                                 subtitleMode='faster-whisper 本地识别', updatedAt=int(time.time()))
    return new_v


def _rule_based_ranges(toks, start_idx, end_idx, max_words=24):
    ranges = []
    a = start_idx
    for i in range(start_idx, end_idx):
        q = toks[i]['w'].rstrip('"\'”’)]}')
        end_punct = q.endswith(('.', '?', '!')) and not q.endswith('..')
        cnt = i - a + 1
        if (end_punct and cnt >= 4) or cnt >= max_words:
            ranges.append((a, i + 1))
            a = i + 1
    if a < end_idx:
        if ranges and (end_idx - a) < 5 and (end_idx - ranges[-1][0]) <= 32:
            ranges[-1] = (ranges[-1][0], end_idx)
        else:
            ranges.append((a, end_idx))
    return ranges


def _local_ranges_to_global(local_ranges, start_idx, end_idx):
    """把 LLM 对本块输出的 1 起始闭区间 [a, b] 列表转为全局 0 起始半开区间列表。
    返回 (ranges, covered_count)：全局区间连续无遗漏覆盖 [start_idx, end_idx)（含尾部未覆盖补齐）。
    """
    seg_len = max(0, end_idx - start_idx)
    clean_local = []
    cur = 1
    for a, b in local_ranges:
        try:
            a = int(a); b = int(b)
        except Exception:
            continue
        a = max(cur, min(seg_len, a))
        b = max(a, min(seg_len, b))
        if b <= a:
            continue
        if a > cur:
            clean_local.append((start_idx + cur - 1, start_idx + a - 1))
        clean_local.append((start_idx + a - 1, start_idx + b))
        cur = b + 1
    if cur <= seg_len:
        clean_local.append((start_idx + cur - 1, end_idx))
    return clean_local


def _sents_from_ranges(toks, times, ranges):
    F = None
    # 在模块内通过全局缓存拿 F 不方便，此处直接实现干净的边界计算（与 F.est_token_end 一致）
    def est_end(i):
        t = times[i]
        nxt = times[i + 1] if i + 1 < len(times) else t + 400
        wlen = max(1, len(toks[i].get('norm') or toks[i]['w']))
        dur = max(130, min(650, wlen * 78 + 40))
        return (min(nxt, t + dur) if nxt - t >= 90 else t + dur)

    def piece_bounds(a, b):
        s = max(0, times[a] - 140)
        e = est_end(b - 1) + 220
        return s, max(e, s + 500)

    # 先清洗 ranges 为连续不重叠区间（重叠区间合并扩展，缝隙补齐后统一走碎段合并）
    n = len(toks)
    raw_norm = []
    for a, b in ranges:
        a = max(0, min(n, int(a)))
        b = max(0, min(n, int(b)))
        if b > a:
            raw_norm.append((a, b))
    raw_norm.sort()
    merged = []
    for a, b in raw_norm:
        if merged and a < merged[-1][1]:  # 仅真重叠合并；相邻半开区间 a == prev_b 必须保持独立
            merged[-1] = (merged[-1][0], max(merged[-1][1], b))
        else:
            merged.append((a, b))
    clean = []
    cur = 0
    for a, b in merged:
        if a > cur:
            clean.append((cur, a))
        clean.append((a, b))
        cur = b
    if cur < n:
        clean.append((cur, n))

    # 合并极短区间（与 F 规则一致：<0.9s 或非完整句 <1.65s）
    def is_tiny(a, b):
        s, e = piece_bounds(a, b)
        dur = e - s
        last_w = toks[b - 1]['w']
        q = last_w.rstrip("\"'”’)]}")
        is_sent = q.endswith(('.', '?', '!')) and not q.endswith('..')
        wc = b - a
        if wc <= 1 and dur < 1800:
            return True
        return dur < 900 or (not is_sent and (dur < 1650 or (wc <= 5 and dur < 2200)))

    work = list(clean)
    for _ in range(4):
        changed = False
        out = []
        i = 0
        while i < len(work):
            a, b = work[i]
            if is_tiny(a, b):
                if out:
                    pa, pb = out[-1]
                    if (b - pa) <= 34 and (piece_bounds(pa, b)[1] - piece_bounds(pa, b)[0]) <= 22000:
                        out[-1] = (pa, b)
                        changed = True
                        i += 1
                        continue
                if i + 1 < len(work):
                    na, nb = work[i + 1]
                    if (nb - a) <= 34 and (piece_bounds(a, nb)[1] - piece_bounds(a, nb)[0]) <= 22000:
                        work[i + 1] = (a, nb)
                        changed = True
                        i += 1
                        continue
            out.append((a, b))
            i += 1
        work = out
        if not changed:
            break

    sents = []
    prev_end = 0
    for a, b in work:
        text = re.sub(r'\s+([.,!?;:])', r'\1', ' '.join(t['w'] for t in toks[a:b])).strip()
        if not text:
            continue
        text = text[0].upper() + text[1:] if text[0].isalpha() else text
        st = int(max(0, times[a] - 140))
        en = int(max(piece_bounds(a, b)[1], st + 650))
        if b < len(times):
            en = min(en, max(st + 550, times[b] - 40))
        if prev_end and st < prev_end:
            st = prev_end
            if en <= st + 200:
                en = st + 600
        dur = en - st
        words = []
        pr = 0
        for k in range(a, b):
            rt = max(pr, max(0, min(dur - 30, int(times[k] - st))))
            words.append({'w': toks[k]['w'], 't': rt})
            pr = rt
        sents.append({'text': text, 'startMs': st, 'endMs': en, 'durMs': dur, 'words': words, 'zh': ''})
        prev_end = en
    return sents


def _run_subtitles_llm(app_ref, v, body, job_id, mode, cfg_or_base, model_label):
    F = app_ref.F
    import subtitle_pipeline as sp
    _set(job_id, stage='获取词级时间流', progress=0.10, message='正在准备词级时间轴供大模型做语义断句…')
    toks, times = [], []
    human, asr = [], []
    try:
        import yt_subtitles
        work = os.path.join(app_ref.LOCAL_DATA_DIR or app_ref.STATE.get('cache') or '/tmp', 'subs', 'regen_' + job_id)
        proxy_url = os.environ.get('HTTPS_PROXY') or os.environ.get('https_proxy') or ''
        cap = yt_subtitles.fetch_youtube_captions(_raw_youtube_id(v), work, F, proxy_url=proxy_url)
        human = cap.get('human_events') or []
        asr = cap.get('asr_words') or []
    except Exception:
        pass
    if len(human) >= 3:
        toks = F.cue_tokens(human)
        times = F.global_align(toks, asr or [])
    else:
        # 无官方字幕时用本地 Whisper 出词流
        import whisper_local
        ap = app_ref.find_local_media(v['id']) or ensure_server_audio(app_ref, v['id'])[0]
        _set(job_id, progress=0.18, message='未取到官方字幕，改用本地 Whisper 生成词级时间供大模型断句…')
        evs, w_asr, _ = whisper_local.transcribe_words({}, F, ap, allow_install=True, timeout=1500)
        base_sents = sp.build_sentences(evs, w_asr, F)
        for s in base_sents:
            for w in s.get('words') or []:
                t_abs = int(s['startMs']) + int(w.get('t') or 0)
                toks.append({'w': w['w'], 'norm': F.normalize_word(w['w']), 't_est': t_abs})
                times.append(t_abs)
    if len(toks) < 6:
        raise RuntimeError('词级时间流为空，无法进行大模型断句')

    # 分块给 LLM 做语义分段（每块约 150 词）
    n = len(toks)
    chunk_size = 150
    ranges = []
    chunks = list(range(0, n, chunk_size))
    for ci, start_idx in enumerate(chunks):
        end_idx = min(n, start_idx + chunk_size)
        seg_words = toks[start_idx:end_idx]
        numbered = ' '.join('%d:%s' % (i + 1, w['w']) for i, w in enumerate(seg_words))
        prog = 0.20 + 0.28 * (ci / max(1, len(chunks)))
        _set(job_id, stage='大模型语义断句 (%d/%d)' % (ci + 1, len(chunks)), progress=prog,
             message='正在用模型 %s 理解第 %d/%d 段语义断句…' % (model_label, ci + 1, len(chunks)))
        sys_p = ('你是英语字幕断句专家。用户给出带局部序号（1:单词 2:单词…）的连续英文词流。'
                 '请按完整语义与口语自然停顿把它们切成适合跟读的完整句子。规则：\n'
                 '1. 尽量不切破固定搭配、从句核心结构与专有名词；每句通常 5~28 个词，短回应可独立成句；\n'
                 '2. 严格只输出一个 JSON 数组，每项为 [起始序号, 结束序号]（闭区间，整数）；\n'
                 '3. 序号必须从 1 开始连续无遗漏、不重叠地覆盖到最后一个词序号 %d。' % len(seg_words))
        local_ranges = []
        try:
            raw, used_model = _run_llm_chat(mode, cfg_or_base, sys_p, numbered, model_label, timeout=150, max_tokens=1600)
            m = re.search(r'\[\s*\[[\s\S]*?\]\s*\]', raw)
            if m:
                arr = json.loads(m.group(0))
                for item in arr:
                    if isinstance(item, list) and len(item) >= 2:
                        local_ranges.append((int(item[0]), int(item[1])))
            model_label = used_model or model_label
        except Exception as e:  # noqa
            _step(job_id, 'llm_chunk_%d' % ci, 'warn', '本块回退内置切句：' + str(e)[:80])
        # 校验本块覆盖并加上全局偏移
        clean_local = _local_ranges_to_global(local_ranges, start_idx, end_idx)
        llm_cov = sum(max(0, min(len(seg_words), int(b)) - max(1, int(a))) for a, b in local_ranges if int(b) > int(a))
        if not local_ranges or llm_cov < len(seg_words) * 0.5:
            # 回退到确定性词流切句（标点边界 + 最大词数约束，索引直接对应 toks）
            ranges.extend(_rule_based_ranges(toks, start_idx, end_idx))
        else:
            ranges.extend(clean_local)

    sents = _sents_from_ranges(toks, times, ranges)
    new_v = sp.assemble_video(F, v['id'], _meta_from_v(v), sents,
                              captions_kind='大模型语义断句',
                              caption_source=('ollama:' if mode == 'ollama' else 'remote-llm:') + model_label)
    if not new_v:
        raise RuntimeError('大模型断句装配失败')
    _preserve_meta_and_zh(v, new_v, app_ref)
    _step(job_id, 'subtitles', 'done', '大模型语义断句 %d 句（%s）' % (new_v['totalSentences'], model_label))
    new_v['materialInfo'] = dict(v.get('materialInfo') or {}, subtitleEngine='llm',
                                 subtitleModel=model_label, subtitleMode='大模型语义断句 + 真实词级时间',
                                 updatedAt=int(time.time()))
    return new_v


# ------------------------------------------------------------------ 中文字幕与 AI 精讲

def _run_zh_task(app_ref, v, body, job_id, progress_range=(0.50, 0.85)):
    import zh_translate
    mode, cfg_or_base, model_label = resolve_llm_cfg(app_ref, body, for_zh=True)
    force = bool(body.get('zhForce'))
    zh_cache = {}
    if app_ref.LOCAL_MAC and app_ref.LOCAL_DATA_DIR:
        zh_cache = zh_translate._load_cache(app_ref.LOCAL_DATA_DIR)
        zh_translate.apply_cached_zh(v, app_ref.LOCAL_DATA_DIR)

    flat = sp_flat(v)
    total = len(flat)
    pending = [s for s in flat if force or not (s.get('zh') or '').strip()]
    if not pending:
        # 即使全部有译文，force=False 时也尝试从缓存补齐（已补齐则无需调用模型）
        _step(job_id, 'zh', 'done', '全部 %d 句中文已就绪（无需重翻）' % total)
        return 0, model_label

    done = total - len(pending)
    p0, p1 = progress_range
    _set(job_id, stage='生成中文字幕', progress=p0,
         message='正在用 %s 翻译中文字幕（%d/%d 句）…' % (model_label, done, total))
    _step(job_id, 'zh', 'running', '%s 翻译中' % model_label)
    # 当前小节优先
    pri_sec = int(body.get('prioritySec') or body.get('sectionN') or 0)
    if pri_sec > 0:
        pri_texts = {s['text'] for sec in v.get('sections') or [] if sec['n'] == pri_sec for s in sec['sentences']}
        pending.sort(key=lambda s: 0 if s['text'] in pri_texts else 1)

    batch_n = 14
    for bi in range(0, len(pending), batch_n):
        batch = pending[bi:bi + batch_n]
        texts = [s['text'] for s in batch]
        trans, used_model = _translate_batch(texts, mode, cfg_or_base, model_label)
        for s, zh in zip(batch, trans):
            if zh:
                s['zh'] = zh
                if zh_cache is not None:
                    zh_cache[zh_translate._cache_key(s['text'])] = zh
        done += sum(1 for z in trans if z)
        frac = (bi + len(batch)) / float(max(1, len(pending)))
        _set(job_id, progress=p0 + (p1 - p0) * frac,
             message='中文字幕生成中（%s）：%d/%d 句' % (used_model, min(total, done), total))
        if zh_cache is not None and (bi % (batch_n * 2) == 0 or bi + batch_n >= len(pending)):
            try:
                zh_translate._save_cache(app_ref.LOCAL_DATA_DIR)
            except Exception:
                pass
        model_label = used_model

    if zh_cache is not None and app_ref.LOCAL_MAC:
        try:
            zh_translate._save_cache(app_ref.LOCAL_DATA_DIR)
        except Exception:
            pass
    missing = sum(1 for s in sp_flat(v) if not (s.get('zh') or '').strip())
    _step(job_id, 'zh', 'done' if missing == 0 else 'warn', '中文就绪 %d/%d 句' % (total - missing, total))
    return missing, model_label


def sp_flat(v):
    out = []
    for sec in v.get('sections') or []:
        out.extend(sec.get('sentences') or [])
    return out


def _extract_json_array(text):
    t = (text or '').strip()
    m = re.search(r'\[[\s\S]*\]', t)
    if not m:
        return []
    raw = m.group(0)
    try:
        obj = json.loads(raw)
        return obj if isinstance(obj, list) else []
    except Exception:
        # 容错：去掉尾逗号再解析
        try:
            obj = json.loads(re.sub(r',\s*([\]}])', r'\1', raw))
            return obj if isinstance(obj, list) else []
        except Exception:
            return []


def _run_lessons_task(app_ref, v, body, job_id, progress_range=(0.85, 0.96)):
    mode, cfg_or_base, model_label = resolve_llm_cfg(app_ref, body, for_zh=False)
    scope = str(body.get('lessonScope') or body.get('scope') or 'section')
    sec_n = int(body.get('sectionN') or 0)
    target_sents = []
    if scope == 'all':
        # 成本闸门：整课默认仍需显式确认；未确认时最多按当前起 20 句处理，防止误触全课烧 Token
        all_flat = sp_flat(v)
        if not body.get('confirmCost'):
            sec_start = next((s['startMs'] for s in (v.get('sections') or []) if s['n'] == sec_n), 0)
            target_sents = [s for s in all_flat if int(s.get('startMs') or 0) >= int(sec_start or 0)][:20]
            _step(job_id, 'lessons', 'info', '成本闸门：未确认全课批量，自动按「当前起 20 句」窗口生成（待处理池共 %d 句）' % len(all_flat))
        else:
            target_sents = all_flat[:160]  # 确认后的整课硬上限 160 句
    elif scope == 'window20':
        all_flat = sp_flat(v)
        sec_start = next((s['startMs'] for s in (v.get('sections') or []) if s['n'] == sec_n), 0)
        target_sents = [s for s in all_flat if int(s.get('startMs') or 0) >= int(sec_start or 0)][:20]
    else:
        secs = v.get('sections') or []
        chosen = next((s for s in secs if s['n'] == sec_n), None) or (secs[0] if secs else None)
        if chosen:
            target_sents = list(chosen.get('sentences') or [])
    if not target_sents:
        _step(job_id, 'lessons', 'warn', '没有可生成精讲的句子')
        return 0, model_label

    p0, p1 = progress_range
    _set(job_id, stage='生成 AI 精讲学习卡', progress=p0,
         message='正在用模型 %s 生成 %d 句精讲卡…' % (model_label, len(target_sents)))
    _step(job_id, 'lessons', 'running', '%s 生成中' % model_label)
    sys_p = (
        '你是资深英语口语与跟读教练。为每条英文句子生成精炼跟读精讲卡。\n'
        '严格只输出 JSON 数组，每个元素必须是 JSON 对象，字段为：\n'
        'n（整数编号，对应输入 [n] 前缀）、zh（地道简体中文译文）、\n'
        'grammar（句式主干与核心搭配，一句话 <=55 字）、\n'
        'sound（连读/弱读/重音/音变提示，具体指出词组，<=65 字）、\n'
        'tip（口语使用场景或替换表达，一句话 <=45 字）。'
    )
    produced = []
    batch_n = 6
    for bi in range(0, len(target_sents), batch_n):
        batch = target_sents[bi:bi + batch_n]
        prompt = '\n'.join('[%d] %s' % (i + 1, s['text']) for i, s in enumerate(batch))
        cards = []
        try:
            raw, used_model = _run_llm_chat(mode, cfg_or_base, sys_p, prompt, model_label, timeout=150, max_tokens=2200)
            cards = _extract_json_array(raw)
            model_label = used_model or model_label
        except Exception as e:  # noqa
            log('精讲批次失败：', str(e)[:120])
        by_idx = {}
        for idx, c in enumerate(cards if isinstance(cards, list) else []):
            if not isinstance(c, dict):
                continue
            try:
                k = int(c.get('n') or (idx + 1)) - 1
            except Exception:
                k = idx
            if 0 <= k < len(batch):
                by_idx[k] = c
        for k, s in enumerate(batch):
            c = by_idx.get(k) or {}
            produced.append({
                'startMs': int(s['startMs']), 'endMs': int(s['endMs']),
                'english': s['text'],
                'zh': str(c.get('zh') or s.get('zh') or ''),
                'grammar': str(c.get('grammar') or ''),
                'sound': str(c.get('sound') or ''),
                'tip': str(c.get('tip') or ''),
                'model': model_label,
                'generatedAt': int(time.time()),
            })
        frac = min(1.0, (bi + len(batch)) / float(len(target_sents)))
        _set(job_id, progress=p0 + (p1 - p0) * frac,
             message='AI 精讲卡生成中（%s）：已处理 %d/%d 句' % (model_label, min(len(target_sents), bi + len(batch)), len(target_sents)))

    existing = list(v.get('aiLessons') or [])
    by_start = {int(x.get('startMs') or 0): x for x in existing if isinstance(x, dict)}
    for card in produced:
        by_start[int(card['startMs'])] = card
    v['aiLessons'] = sorted(by_start.values(), key=lambda x: int(x.get('startMs') or 0))
    v['materialInfo'] = dict(v.get('materialInfo') or {}, lessonsModel=model_label,
                             lessonsCount=len(v['aiLessons']), updatedAt=int(time.time()))
    _step(job_id, 'lessons', 'done', '生成 %d 张精讲卡（累计 %d 张）' % (len(produced), len(v['aiLessons'])))
    return len(produced), model_label


# ------------------------------------------------------------------ 任务入口与推送

def _push_to_remote(push_base, v):
    base = push_base.rstrip('/')
    url = base + '/api/material/save_override'
    payload = json.dumps({'video': v}, ensure_ascii=False).encode('utf-8')
    req = urllib.request.Request(url, data=payload, method='POST',
                                 headers={'Content-Type': 'application/json'})
    cfg = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    with cfg.open(req, timeout=60) as r:
        obj = json.loads(r.read().decode('utf-8', 'replace'))
    if not obj.get('ok'):
        raise RuntimeError(obj.get('detail') or obj.get('error') or '远端服务器拒绝保存覆盖素材')


def start_regenerate(app_ref, body):
    vid = str(body.get('id') or '').strip()
    v = app_ref.STATE['videos'].get(vid)
    if not v:
        raise ValueError('课程不存在：' + vid)
    engine = str(body.get('engine') or 'segment').strip()
    if engine not in ('segment', 'whisper', 'llm'):
        raise ValueError('不支持的引擎类型：' + engine)
    tasks = body.get('tasks') or ['subtitles', 'zh']
    if isinstance(tasks, str):
        tasks = [tasks]
    tasks = [t for t in ('subtitles', 'zh', 'lessons') if t in tasks]
    if not tasks:
        raise ValueError('请至少勾选一项要生成的内容（字幕 / 中文 / 精讲）')

    jid = _new_job('regenerate', vid, v.get('title') or vid)

    def run():
        try:
            # 每次基于当前内存最新版本做深拷贝，避免污染原对象中途状态
            cur = copy.deepcopy(app_ref.STATE['videos'].get(vid) or v)
            llm_mode, llm_cfg, llm_model = None, None, ''
            need_llm = ('lessons' in tasks) or ('subtitles' in tasks and engine == 'llm')
            if need_llm:
                llm_mode, llm_cfg, llm_model = resolve_llm_cfg(app_ref, body, for_zh=False)
            out = cur
            if 'subtitles' in tasks:
                _set(jid, progress=0.06, stage='准备重生成字幕', message='已选择字幕重生成引擎：' + engine)
                if engine == 'segment':
                    out = _run_subtitles_segment(app_ref, cur, body, jid)
                elif engine == 'whisper':
                    out = _run_subtitles_whisper(app_ref, cur, body, jid)
                else:
                    out = _run_subtitles_llm(app_ref, cur, body, jid, llm_mode, llm_cfg, llm_model)
            else:
                _step(jid, 'subtitles', 'done', '保持现有字幕不变')

            if 'zh' in tasks:
                _run_zh_task(app_ref, out, body, jid, (0.46 if 'subtitles' in tasks else 0.08, 0.82 if 'lessons' in tasks else 0.92))
            else:
                _step(jid, 'zh', 'done', '保持现有中文不变')

            if 'lessons' in tasks:
                _run_lessons_task(app_ref, out, body, jid, (0.84, 0.96))

            # 可选：同时把课程音频落地到本机服务端缓存
            if body.get('downloadAudio'):
                _set(jid, stage='缓存课程音频', progress=0.96, message='正在把课程音频缓存到本机服务端磁盘…')
                try:
                    ap_path, ok_a = ensure_server_audio(app_ref, vid)
                    _step(jid, 'audio_cache', 'done', ('本地音频 ' + os.path.basename(ap_path)) if ap_path else '音频已预热')
                except Exception as e:  # noqa
                    _step(jid, 'audio_cache', 'warn', '音频缓存未完成：' + str(e)[:120])

            # 校验结构并清理临时无内容字段
            clean = validate_and_sanitize_course(out, app_ref.F)
            for extra in ('aiLessons', 'materialInfo'):
                if extra in out:
                    clean[extra] = out[extra]

            cache_targets = body.get('cacheTargets') or []
            if isinstance(cache_targets, str):
                cache_targets = [cache_targets]
            cache_local = bool(body.get('cacheLocal', True)) or 'local' in cache_targets
            cache_server = bool(body.get('cacheServer', True)) or 'server' in cache_targets

            # 「缓存到本地」与「缓存到服务器」在本机模式下都写入本机引擎覆盖库（重启自动加载）；
            # 若用户只勾了本地、不勾服务器且当前是普通远端服务器，则仅在返回 payload 中下发、不写远端覆盖库。
            persist_on_this_server = app_ref.LOCAL_MAC or cache_server
            saved_this = False
            if persist_on_this_server:
                _set(jid, stage='持久化学习素材', progress=0.98, message='正在保存到服务器持久化覆盖库…')
                clean = save_course_override(app_ref, clean)
                saved_this = True
            else:
                # 远端服务器只更新内存（不落覆盖盘），同时尽力写 zh_cache（local_mac 专属逻辑已跳过）
                app_ref.STATE['videos'][vid] = clean

            _set(jid, cachedLocal=cache_local or app_ref.LOCAL_MAC, cachedServer=cache_server or app_ref.LOCAL_MAC)

            push_base = str(body.get('pushRemoteBase') or '').strip()
            pushed_msg = ''
            if push_base.startswith('http') and clean.get('id'):
                try:
                    _set(jid, progress=0.99, message='正在把素材同步推送到远端服务器 %s…' % push_base)
                    _push_to_remote(push_base, clean)
                    pushed_msg = push_base
                    log('素材已同步推送到远端服务器 %s (%s)' % (push_base, vid))
                except Exception as e:  # noqa
                    log('推送远端服务器失败：', str(e)[:160])
                    _set(jid, pushedRemote='失败：' + str(e)[:80])

            # 统计汇总
            sents = sp_flat(clean)
            tiny_n = sum(1 for s in sents if (int(s['endMs']) - int(s['startMs'])) < 1150)
            zh_done = sum(1 for s in sents if (s.get('zh') or '').strip())
            stats = {
                'sections': clean['totalSections'], 'sentences': clean['totalSentences'],
                'zhDone': zh_done, 'zhTotal': clean['totalSentences'], 'shortBelow1_15s': tiny_n,
                'aiLessons': len(clean.get('aiLessons') or []), 'subtitleEngine': engine,
                'cachedThisServer': saved_this,
            }
            _set(jid, status='done', stage='完成', progress=1.0,
                 message='学习素材已重新生成（%d 节 / %d 句，中文 %d/%d，精讲卡 %d 张）' % (
                     clean['totalSections'], clean['totalSentences'], zh_done, clean['totalSentences'],
                     stats['aiLessons']),
                 stats=stats, resultVideo=clean, pushedRemote=pushed_msg)
            log('重生成任务完成 %s %s 句=%d' % (vid, engine, clean['totalSentences']))
        except Exception as e:  # noqa
            log('重生成任务失败 %s：%r' % (vid, e))
            _set(jid, status='error', stage='生成失败', message=str(e)[:320])

    threading.Thread(target=run, daemon=True, name='material-regen-' + jid).start()
    return jid


def start_prefetch(app_ref, body):
    vid = str(body.get('id') or '').strip()
    v = app_ref.STATE['videos'].get(vid)
    if not v:
        raise ValueError('课程不存在：' + vid)
    do_audio = body.get('downloadAudio', True)
    do_zh = body.get('zh', True)
    # 同一课程若已有正在运行的预取任务则直接复用，避免重复下载
    with JOBS_LOCK:
        for j in JOBS.values():
            if j.get('kind') == 'prefetch' and j.get('videoId') == vid and j.get('status') == 'running':
                return j['jobId']
    jid = _new_job('prefetch', vid, v.get('title') or vid)

    def run():
        try:
            cur = app_ref.STATE['videos'].get(vid) or v
            cached_audio_mb = 0.0
            if do_audio:
                _set(jid, stage='预取课程音频', progress=0.1, message='正在后台预下载课程音频到服务端缓存…')
                try:
                    def ap_prog(frac):
                        _set(jid, progress=0.1 + 0.55 * max(0.0, min(1.0, frac)),
                             message='正在缓存课程音频到服务器：%.0f%%' % (frac * 100))
                    ap_path, _ = ensure_server_audio(app_ref, vid, on_progress=ap_prog)
                    if ap_path and os.path.isfile(ap_path):
                        cached_audio_mb = round(os.path.getsize(ap_path) / 1048576.0, 1)
                    _step(jid, 'audio', 'done', ('音频已缓存 %.1f MB' % cached_audio_mb) if cached_audio_mb else '音频已就绪')
                except Exception as e:  # noqa
                    _step(jid, 'audio', 'warn', '音频预取失败：' + str(e)[:120])
            if do_zh:
                import zh_translate
                if app_ref.LOCAL_MAC:
                    zh_translate.apply_cached_zh(cur, app_ref.LOCAL_DATA_DIR)
                    prog = zh_translate.course_zh_progress(cur)
                    if prog['total'] > prog['done'] and not prog['running']:
                        pri = [s['text'] for sec in (cur.get('sections') or [])[:2] for s in sec['sentences']][:20]
                        zh_translate.translate_course(cur, app_ref.LOCAL_DATA_DIR,
                                                      persist_cb=app_ref.persist_local_custom_courses,
                                                      priority_texts=pri)
                    _set(jid, stage='补齐中文字幕', progress=0.70, message='正在后台补齐中文字幕…')
                    for _ in range(900):
                        p = zh_translate.course_zh_progress(cur)
                        if not p['running']:
                            break
                        frac = (p['done'] / float(max(1, p['total']))) if p['total'] else 0.0
                        _set(jid, progress=0.68 + 0.30 * min(1.0, frac),
                             message='中文字幕后台生成中：%d/%d 句' % (p['done'], p['total']))
                        time.sleep(1.5)
                    p_end = zh_translate.course_zh_progress(cur)
                    _step(jid, 'zh', 'done' if not p_end['error'] else 'warn',
                          '中文就绪 %d/%d' % (p_end['done'], p_end['total']))
                    # 同步写回内存覆盖库（若原本有 override，把最新 zh 落盘）
                    with OVERRIDES_LOCK:
                        already_ov = vid in OVERRIDES['ids']
                    if already_ov:
                        try:
                            save_course_override(app_ref, cur)
                        except Exception:
                            pass
            _set(jid, status='done', stage='预取完成', progress=1.0,
                 message='课程后台预取完成' + ('（音频 %.1f MB 已落地）' % cached_audio_mb if cached_audio_mb else ''),
                 stats={'serverAudioMB': cached_audio_mb})
        except Exception as e:  # noqa
            _set(jid, status='error', stage='预取失败', message=str(e)[:300])

    threading.Thread(target=run, daemon=True, name='material-prefetch-' + jid).start()
    return jid


def course_cache_status(app_ref, vid):
    v = app_ref.STATE['videos'].get(vid)
    if not v:
        return None
    local_p = app_ref.find_local_media(vid) if app_ref.LOCAL_MAC else None
    audio_mb = round(os.path.getsize(local_p) / 1048576.0, 1) if local_p and os.path.isfile(local_p) else 0.0
    sents = sp_flat(v)
    zh_done = sum(1 for s in sents if (s.get('zh') or '').strip())
    mem_cached = False
    if not app_ref.LOCAL_MAC:
        s = app_ref.MEDIA.get(vid)
        mem_cached = bool(s and s.get('done') and not s.get('err'))
    with OVERRIDES_LOCK:
        ov = vid in OVERRIDES['ids']
    return {
        'ok': True, 'id': vid,
        'serverAudioCached': bool(local_p) or mem_cached,
        'serverAudioMB': audio_mb,
        'zhDone': zh_done, 'zhTotal': len(sents),
        'overrideCached': ov,
        'aiLessonsCount': len(v.get('aiLessons') or []),
        'localEngine': bool(app_ref.LOCAL_MAC),
    }
