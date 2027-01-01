#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""ShadowingTalk 本地视频上传与一站式学习内容生成引擎（Mac 本机独立引擎专用）。

核心职责：
1. 本地视频存储目录配置与白名单校验（local_video_config.json，默认 ~/Pictures/ShadowingTalkVideo）；
2. 本地路径直入库（彻底取消 65MB Base64 限制），支持 MP4 / MOV / M4V（H.264 & HEVC）；
3. 四阶段自动生成管线：
   - 阶段 1：媒体路径校验、封面落盘与音轨绑定；
   - 阶段 2：外挂 SRT/VTT 优先 → 本机 Whisper → macOS 端侧 ASR 兜底 → 断句/词级时间/音变/语块/分节；
   - 阶段 3（解锁开课闸门）：第 1 小节中文字幕 + 第 1 小节逐句 AI 语法/发音/技巧精讲卡 → 立即解锁可学；
   - 阶段 4（后台全量补齐）：逐节后台补齐剩余全部中文字幕与逐句 AI 语法精讲卡，按批落盘，支持暂停/继续/插队/重启断点续跑；
4. 路径更新（目录迁移 / 缺失重定位）与安全删除课程（严格边界校验）。
"""
import copy
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import urllib.error
import uuid

ALLOWED_VIDEO_EXTS = ('.mp4', '.mov', '.m4v')

ENRICH_LOCK = threading.Lock()
ENRICH_CTRL = {}  # vid -> {'paused': bool, 'cancelled': bool, 'priority_section': int, 'running': bool, 'current_section': int}


def log(*a):
    print(time.strftime('[%H:%M:%S]'), '[local_video]', *a, flush=True)


def default_video_dir():
    return os.path.join(os.path.expanduser('~'), 'Pictures', 'ShadowingTalkVideo')


def video_mime_for(path):
    ext = os.path.splitext(str(path or ''))[1].lower()
    if ext == '.mov':
        return 'video/quicktime'
    return 'video/mp4'


def _config_file(local_data_dir):
    return os.path.join(local_data_dir, 'local_video_config.json')


def load_video_config(local_data_dir):
    default_dir = default_video_dir()
    if not local_data_dir:
        return {'videoDir': default_dir, 'knownDirs': [default_dir]}
    p = _config_file(local_data_dir)
    if not os.path.isfile(p):
        return {'videoDir': default_dir, 'knownDirs': [default_dir]}
    try:
        with open(p, 'r', encoding='utf-8') as f:
            obj = json.load(f)
        vdir = str(obj.get('videoDir') or '').strip() or default_dir
        known = [str(x).strip() for x in (obj.get('knownDirs') or []) if str(x).strip()]
        for d in (default_dir, vdir):
            if d not in known:
                known.append(d)
        return {'videoDir': vdir, 'knownDirs': known}
    except Exception:
        return {'videoDir': default_dir, 'knownDirs': [default_dir]}


def save_video_config(local_data_dir, video_dir):
    cfg = load_video_config(local_data_dir)
    clean_dir = os.path.expanduser(str(video_dir or '').strip()) or default_video_dir()
    clean_dir = os.path.abspath(clean_dir)
    known = list(cfg.get('knownDirs') or [])
    if clean_dir not in known:
        known.append(clean_dir)
    out = {'videoDir': clean_dir, 'knownDirs': known[-20:], 'updatedAt': int(time.time())}
    if local_data_dir:
        os.makedirs(local_data_dir, exist_ok=True)
        p = _config_file(local_data_dir)
        tmp = p + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            json.dump(out, f, ensure_ascii=False, indent=2)
        os.replace(tmp, p)
    return out


def is_managed_video_path(path, local_data_dir):
    """确认路径位于受管的本地视频目录或其历史目录内，防止误删任意用户文件。"""
    if not path:
        return False
    try:
        real_p = os.path.realpath(path)
    except OSError:
        return False
    cfg = load_video_config(local_data_dir)
    roots = list(cfg.get('knownDirs') or []) + [default_video_dir()]
    if local_data_dir:
        roots.append(os.path.join(local_data_dir, 'video'))
    for root in roots:
        if not root:
            continue
        try:
            real_r = os.path.realpath(root)
            if os.path.commonpath([real_p, real_r]) == real_r and real_p != real_r:
                return True
        except ValueError:
            continue
    return False


# ------------------------------------------------------------------ LLM 解析与精讲生成

def resolve_auto_llm(app_mod, for_zh=False):
    """自动解析当前可用的 LLM（优先已配置 LLM，其次本机 Ollama）。不可用返回 None。"""
    import zh_translate
    if app_mod.llm_ready():
        base = (app_mod.LLM.get('base') or '').rstrip('/')
        model = app_mod.LLM.get('model') or 'qwen2.5:14b'
        key = app_mod.LLM.get('key') or 'ollama-local'
        if for_zh and (base.startswith('http://127.0.0.1:11434') or base.startswith('http://localhost:11434')):
            models = zh_translate.list_ollama_models(base) or []
            mt = 'hy-mt2:latest' if 'hy-mt2:latest' in models else next((m for m in models if 'hy-mt2' in m.lower()), '')
            if mt:
                return 'ollama', base, mt
        return 'openai', {'base': base, 'key': key, 'model': model}, model

    # 兜底探测本机 Ollama
    models = zh_translate.list_ollama_models('http://127.0.0.1:11434/v1') or []
    if not models:
        return None
    if for_zh:
        chosen = ('hy-mt2:latest' if 'hy-mt2:latest' in models
                  else next((m for m in models if 'hy-mt2' in m.lower()), '')
                  or models[0])
        return 'ollama', 'http://127.0.0.1:11434/v1', chosen
    chats = [m for m in models if 'mt' not in m.lower() and 'embed' not in m.lower()] or list(models)
    chosen = 'qwen2.5:14b' if 'qwen2.5:14b' in chats else chats[0]
    return 'ollama', 'http://127.0.0.1:11434/v1', chosen


def _chat_with_retry(mode, cfg_or_base, sys_p, user_p, model_label, timeout=150, max_tokens=2400, retries=3):
    import material_studio
    last_err = None
    for attempt in range(retries):
        try:
            return material_studio._run_llm_chat(
                mode, cfg_or_base, sys_p, user_p, model_label, timeout=timeout, max_tokens=max_tokens)
        except urllib.error.HTTPError as e:
            last_err = e
            if e.code == 429 or e.code >= 500:
                time.sleep(min(20.0, 2.0 * (2 ** attempt)))
                continue
            raise
        except Exception as e:  # noqa
            last_err = e
            if attempt + 1 < retries:
                time.sleep(min(10.0, 1.5 * (attempt + 1)))
                continue
            raise
    raise last_err


def _compute_enrichment_counts(v):
    flat = [s for sec in (v.get('sections') or []) for s in (sec.get('sentences') or [])]
    total = len(flat)
    zh_done = sum(1 for s in flat if (s.get('zh') or '').strip())
    existing_starts = {
        int(c.get('startMs') or 0)
        for c in (v.get('aiLessons') or [])
        if isinstance(c, dict) and ((c.get('grammar') or '').strip() or (c.get('sound') or '').strip())
    }
    lessons_done = sum(1 for s in flat if int(s.get('startMs') or 0) in existing_starts)
    return total, zh_done, lessons_done


def _update_enrichment_status(v, state, current_section=0, last_error=''):
    total, zh_done, lessons_done = _compute_enrichment_counts(v)
    st = dict(v.get('enrichmentStatus') or {})
    st.update({
        'state': state,
        'zhDone': zh_done,
        'zhTotal': total,
        'lessonsDone': lessons_done,
        'lessonsTotal': total,
        'mindMapReady': True,
        'currentSection': int(current_section or 0),
        'lastError': str(last_error or '')[:240],
        'updatedAt': int(time.time()),
    })
    v['enrichmentStatus'] = st
    return st


def _translate_sentences(app_mod, v, sents, llm_zh):
    """翻译指定句子列表中缺失中文的句子，并回写 zh_translate 缓存。"""
    import material_studio, zh_translate
    if app_mod.LOCAL_MAC and app_mod.LOCAL_DATA_DIR:
        zh_cache = zh_translate._load_cache(app_mod.LOCAL_DATA_DIR)
        zh_translate.apply_cached_zh(v, app_mod.LOCAL_DATA_DIR)
    else:
        zh_cache = None
    pending = [s for s in sents if not (s.get('zh') or '').strip()]
    if not pending or not llm_zh:
        return 0
    mode, cfg_or_base, model_label = llm_zh
    translated = 0
    batch_n = 12
    for bi in range(0, len(pending), batch_n):
        batch = pending[bi:bi + batch_n]
        texts = [s['text'] for s in batch]
        try:
            trans, used_model = material_studio._translate_batch(texts, mode, cfg_or_base, model_label)
            model_label = used_model or model_label
        except Exception as e:  # noqa
            log('中文翻译批次失败：', str(e)[:140])
            trans = [''] * len(batch)
        for s, zh in zip(batch, trans):
            if zh and zh.strip():
                s['zh'] = zh.strip()
                translated += 1
                if zh_cache is not None:
                    zh_cache[zh_translate._cache_key(s['text'])] = s['zh']
    if zh_cache is not None and app_mod.LOCAL_MAC and app_mod.LOCAL_DATA_DIR:
        try:
            zh_translate._save_cache(app_mod.LOCAL_DATA_DIR)
        except Exception:
            pass
    return translated


_GRAMMAR_SYS_PROMPT = (
    '你是资深英语口语、语法与跟读教练。为每条英文句子生成结构化精讲卡。\n'
    '严格只输出 JSON 数组，不要输出任何额外说明或 Markdown 围栏，每个元素必须是 JSON 对象，字段为：\n'
    'n（整数编号，对应输入 [n] 前缀）、\n'
    'zh（地道简体中文意译）、\n'
    'grammar（句式主干拆解：主谓宾/从句/非谓语/时态语态 + 核心搭配，<=80 字）、\n'
    'sound（具体词组的连读/弱读/失爆/重音/语调提示，<=70 字）、\n'
    'tip（口语使用场景、常见坑或高频替换表达，<=60 字）、\n'
    'keyPhrases（字符串数组，提取本句最值得记忆的 1~2 个核心短语及简短释义，例如 ["give it a shot（试一试）"]）。'
)


def _generate_lessons_for_sentences(v, sents, llm_chat, on_batch=None, check_stop=None):
    """为指定句子列表生成逐句语法/发音/技巧精讲卡（6 句/批，缺失句自动重试 1 次）。"""
    import material_studio
    if not sents or not llm_chat:
        return 0
    mode, cfg_or_base, model_label = llm_chat
    existing = list(v.get('aiLessons') or [])
    by_start = {int(c.get('startMs') or 0): c for c in existing if isinstance(c, dict)}
    pending = [
        s for s in sents
        if int(s.get('startMs') or 0) not in by_start
        or not (by_start[int(s.get('startMs') or 0)].get('grammar') or '').strip()
    ]
    if not pending:
        return 0

    produced_count = 0
    batch_n = 6

    def _run_batch(batch):
        nonlocal model_label
        prompt = '\n'.join('[%d] %s' % (i + 1, s['text']) for i, s in enumerate(batch))
        raw, used_model = _chat_with_retry(mode, cfg_or_base, _GRAMMAR_SYS_PROMPT, prompt,
                                           model_label, timeout=150, max_tokens=2400)
        model_label = used_model or model_label
        cards = material_studio._extract_json_array(raw)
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
        return by_idx

    for bi in range(0, len(pending), batch_n):
        if check_stop and check_stop():
            break
        batch = pending[bi:bi + batch_n]
        by_idx = {}
        try:
            by_idx = _run_batch(batch)
        except Exception as e:  # noqa
            log('语法精讲批次失败：', str(e)[:160])

        # 缺失语法字段的句子自动补试 1 次
        missing_idx = [k for k in range(len(batch)) if not str((by_idx.get(k) or {}).get('grammar') or '').strip()]
        if missing_idx and len(missing_idx) < len(batch) and not (check_stop and check_stop()):
            retry_batch = [batch[k] for k in missing_idx]
            try:
                retried = _run_batch(retry_batch)
                for rk, orig_k in enumerate(missing_idx):
                    if rk in retried and str(retried[rk].get('grammar') or '').strip():
                        by_idx[orig_k] = retried[rk]
            except Exception:
                pass

        for k, s in enumerate(batch):
            c = by_idx.get(k) or {}
            zh_val = str(c.get('zh') or s.get('zh') or '').strip()
            if zh_val and not (s.get('zh') or '').strip():
                s['zh'] = zh_val
            kp_raw = c.get('keyPhrases')
            key_phrases = [str(x).strip()[:80] for x in kp_raw[:3] if str(x).strip()] if isinstance(kp_raw, list) else []
            grammar_val = str(c.get('grammar') or '').strip()
            sound_val = str(c.get('sound') or '').strip()
            tip_val = str(c.get('tip') or '').strip()
            if not (grammar_val or sound_val or tip_val):
                continue
            by_start[int(s['startMs'])] = {
                'startMs': int(s['startMs']),
                'endMs': int(s['endMs']),
                'english': s['text'],
                'zh': zh_val,
                'grammar': grammar_val,
                'sound': sound_val,
                'tip': tip_val,
                'keyPhrases': key_phrases,
                'model': model_label,
                'generatedAt': int(time.time()),
            }
            produced_count += 1

        v['aiLessons'] = sorted(by_start.values(), key=lambda x: int(x.get('startMs') or 0))
        v['materialInfo'] = dict(v.get('materialInfo') or {}, lessonsModel=model_label,
                                 lessonsCount=len(v['aiLessons']), updatedAt=int(time.time()))
        if on_batch:
            on_batch(min(len(pending), bi + len(batch)), len(pending), model_label)
    return produced_count


# ------------------------------------------------------------------ 一站式本地视频导入

def _apply_local_video_meta(v, ctx):
    v['customLocal'] = True
    v['sourceType'] = 'local_video'
    v['audioPlayable'] = True
    v['audioSource'] = 'local'
    v['noOriginalVideo'] = False
    v['customUrl'] = ''
    v['captionVersion'] = 2
    v['channel'] = '本地视频'
    v['thumbnail'] = '/api/cover/' + v['id']
    v['localVideoPath'] = ctx['videoPath']
    v['videoMime'] = video_mime_for(ctx['videoPath'])
    meta = ctx.get('videoMeta') or {}
    v['videoCodec'] = str(meta.get('codec') or '')
    v['videoWidth'] = int(meta.get('width') or 0)
    v['videoHeight'] = int(meta.get('height') or 0)
    v['fileSizeBytes'] = int(meta.get('fileSizeBytes') or (os.path.getsize(ctx['videoPath']) if os.path.isfile(ctx['videoPath']) else 0))
    v['mediaHash'] = str(meta.get('mediaHash') or '')
    if meta.get('durationSec') and int(meta.get('durationSec') or 0) > 0:
        v['durationSec'] = max(int(v.get('durationSec') or 0), int(meta['durationSec']))


def _persist_course_and_override(app_mod, v):
    app_mod.persist_local_custom_courses()
    try:
        import material_studio
        material_studio.save_course_override(app_mod, v)
    except Exception as e:  # noqa
        log('写入课程覆盖库跳过：', str(e)[:120])


def finalize_local_video_course(app_mod, job_id, v, ctx):
    """阶段 3（首波解锁）+ 注册入库 + 触发阶段 4（后台全量补齐）。可供 SRT / Whisper / macOS ASR 共用。"""
    import local_import
    _apply_local_video_meta(v, ctx)
    vid = v['id']
    dest_m4a = ctx['audioPath']

    # 先持久化课程，避免后续 LLM 阶段失败丢失字幕
    app_mod.register_local_custom_course(v, dest_m4a, False)

    auto_enrich = bool(ctx.get('autoEnrich', True))
    llm_chat = resolve_auto_llm(app_mod, for_zh=False) if auto_enrich else None
    llm_zh = resolve_auto_llm(app_mod, for_zh=True) if auto_enrich else None

    secs = v.get('sections') or []
    first_sents = list(secs[0].get('sentences') or []) if secs else []

    if auto_enrich and (llm_chat or llm_zh) and first_sents:
        local_import._set(job_id, stage='生成第 1 节中文字幕', progress=0.68,
                          message='正在翻译第 1 小节中文字幕（共 %d 句），完成后立即解锁开课…' % len(first_sents))
        try:
            _translate_sentences(app_mod, v, first_sents, llm_zh or llm_chat)
        except Exception as e:  # noqa
            log('第 1 节中文翻译异常：', str(e)[:160])

        local_import._set(job_id, stage='生成第 1 节语法与发音精讲', progress=0.78,
                          message='正在生成第 1 小节逐句语法拆解与发音精讲卡（%d 句）…' % len(first_sents))
        try:
            def _on_b(done_n, tot_n, mdl):
                frac = done_n / float(max(1, tot_n))
                local_import._set(job_id, progress=0.78 + 0.16 * frac,
                                  message='第 1 节语法精讲生成中（%s）：%d/%d 句' % (mdl, done_n, tot_n))
            _generate_lessons_for_sentences(v, first_sents, llm_chat or llm_zh, on_batch=_on_b)
        except Exception as e:  # noqa
            log('第 1 节语法精讲异常：', str(e)[:160])

        total, zh_done, lessons_done = _compute_enrichment_counts(v)
        if total > 0 and zh_done >= total and lessons_done >= total:
            _update_enrichment_status(v, 'ready_full', current_section=0)
            msg = '导入完成：%d 句字幕、中文与全课语法精讲已全部就绪！' % total
        else:
            _update_enrichment_status(v, 'enriching', current_section=2 if len(secs) > 1 else 1)
            msg = '第 1 节已就绪可立即学习（共 %d 句），其余小节中文与语法精讲正在后台自动补齐…' % total
    elif not auto_enrich:
        _update_enrichment_status(v, 'paused', current_section=0)
        msg = '导入完成：%d 句字幕已就绪，可随时在课程详情页补齐 AI 翻译与语法精讲。' % v.get('totalSentences', 0)
    else:
        _update_enrichment_status(v, 'needs_ai', current_section=0,
                                  last_error='未检测到本机 Ollama 或云端大模型配置，已先解锁字幕跟读')
        msg = '导入完成：%d 句字幕与本地导图已就绪（配置 AI 模型后可一键补齐中文与逐句语法精讲）' % v.get('totalSentences', 0)

    _persist_course_and_override(app_mod, v)
    local_import._set(job_id, status='done', stage='已就绪，开始学习', progress=1.0,
                      videoId=vid, title=v['title'], message=msg)

    if (v.get('enrichmentStatus') or {}).get('state') == 'enriching':
        enqueue_enrichment(app_mod, vid)


def start_local_video_import(app_mod, payload):
    """创建本地视频上传导入任务，复用 local_import.JOBS 轮询与 macOS Speech 兜底协议。"""
    import local_import
    video_path = os.path.abspath(os.path.expanduser(str(payload.get('videoPath') or '').strip()))
    if not video_path or not os.path.isfile(video_path):
        raise ValueError('本地视频文件不存在：%s' % video_path)
    ext = os.path.splitext(video_path)[1].lower()
    if ext not in ALLOWED_VIDEO_EXTS:
        raise ValueError('暂不支持该视频封装格式（%s），当前支持 MP4 / MOV / M4V 原生格式' % (ext or '未知'))

    vid = str(payload.get('videoId') or '').strip()
    if not vid or not re.match(r'^[A-Za-z0-9_-]{4,48}$', vid):
        vid = 'imp_v' + uuid.uuid4().hex[:9]
    title = str(payload.get('title') or '').strip() or os.path.splitext(os.path.basename(video_path))[0]
    title = title[:90]

    job_id = uuid.uuid4().hex[:12]
    with local_import.JOBS_LOCK:
        for old in list(local_import.JOBS.keys())[:-30]:
            local_import.JOBS.pop(old, None)
        local_import.JOBS[job_id] = {
            'jobId': job_id,
            'status': 'running',
            'stage': '准备本地视频课程',
            'progress': 0.08,
            'message': '正在校验视频与音轨…',
            'videoId': vid,
            'title': title,
            'kind': 'local_video',
            'url': '',
        }

    ctx = {
        'vid': vid,
        'title': title,
        'videoPath': video_path,
        'audioPath': str(payload.get('audioPath') or '').strip(),
        'coverPath': str(payload.get('coverPath') or '').strip(),
        'videoMeta': payload.get('videoMeta') if isinstance(payload.get('videoMeta'), dict) else {},
        'srt': str(payload.get('srt') or '').strip(),
        'srtPath': str(payload.get('srtPath') or '').strip(),
        'autoEnrich': bool(payload.get('autoEnrich', True)),
    }
    t = threading.Thread(target=_run_local_video_job, args=(app_mod, job_id, ctx),
                         daemon=True, name='local-video-import-' + job_id)
    t.start()
    return job_id


def _run_local_video_job(app_mod, job_id, ctx):
    import local_import, text_material
    F = local_import.CFG['F']
    vid = ctx['vid']
    title = ctx['title']
    video_path = ctx['videoPath']
    media_dir = local_import.CFG['media_dir']
    os.makedirs(media_dir, exist_ok=True)
    dest_m4a = os.path.join(media_dir, vid + '.m4a')

    try:
        # 1) 封面落地到本机封面目录
        cover_src = ctx.get('coverPath') or ''
        if cover_src and os.path.isfile(cover_src):
            covers_dir = os.path.join(app_mod.LOCAL_DATA_DIR, 'covers')
            os.makedirs(covers_dir, exist_ok=True)
            cover_dst = os.path.join(covers_dir, vid + '.jpg')
            if os.path.realpath(cover_src) != os.path.realpath(cover_dst):
                shutil.copyfile(cover_src, cover_dst)

        # 2) 主时钟音轨落地（优先使用 Swift AVAssetExportSession 已提取的 m4a，否则用 afconvert 提取）
        src_audio = ctx.get('audioPath') or ''
        if src_audio and os.path.isfile(src_audio) and os.path.getsize(src_audio) > 4096:
            if os.path.realpath(src_audio) != os.path.realpath(dest_m4a):
                shutil.copyfile(src_audio, dest_m4a)
        else:
            local_import._set(job_id, stage='提取视频音轨', progress=0.18, message='正在从本地视频提取标准音轨…')
            r = subprocess.run(['/usr/bin/afconvert', '-f', 'm4af', '-d', 'aac', video_path, dest_m4a],
                               capture_output=True, timeout=600)
            if r.returncode != 0 or not os.path.isfile(dest_m4a):
                raise RuntimeError('提取视频音轨失败：' + r.stderr.decode('utf-8', 'replace')[:200])
        ctx['audioPath'] = dest_m4a

        # 3) 阶段 2：外挂字幕优先 → 本机 Whisper → macOS Speech 兜底
        srt_text = ctx.get('srt') or ''
        if not srt_text and ctx.get('srtPath') and os.path.isfile(ctx['srtPath']):
            with open(ctx['srtPath'], 'r', encoding='utf-8', errors='replace') as f:
                srt_text = f.read().strip()

        if srt_text:
            local_import._set(job_id, stage='解析外挂字幕与时间轴', progress=0.38, message='正在对齐外挂字幕与逐词时间轴…')
            cues = text_material.parse_srt(srt_text)
            if not cues:
                raise ValueError('外挂字幕未解析出有效时间轴，请检查 SRT/VTT 格式')
            timed = []
            prev_en = 0
            for c in cues:
                st = max(prev_en, c['startMs'])
                en = max(st + 250, c['endMs'])
                timed.append({'text': c['text'], 'startMs': st, 'endMs': en})
                prev_en = en
            v = text_material._assemble_from_timed_sentences(F, vid, title, timed, '本地视频 + 外挂字幕', 'local-srt')
            finalize_local_video_course(app_mod, job_id, v, ctx)
            return

        # 尝试本机 faster-whisper
        try:
            local_import._set(job_id, stage='本机 Whisper 离线识别字幕', progress=0.30,
                              message='未附带外挂字幕，正在用本机 Whisper 识别英文字幕与词级时间戳…')
            v = local_import._whisper_build_video(job_id, vid, {'id': vid, 'title': title},
                                                  dest_m4a, False, '', F)
            if v and v.get('totalSentences', 0) >= 1:
                v['captionsKind'] = '本地视频 · Whisper 识别'
                finalize_local_video_course(app_mod, job_id, v, ctx)
                return
        except Exception as e:  # noqa
            log('本机 Whisper 不可用或转写失败，转交 macOS 端侧语音识别兜底：', str(e)[:180])

        # 回退 macOS SpeechTranscriber
        with local_import.JOBS_LOCK:
            j = local_import.JOBS.get(job_id)
            if j is not None:
                j['pending'] = {
                    'vid': vid,
                    'slim': {'id': vid, 'title': title},
                    'is_bili': False,
                    'url': '',
                    'local_video': ctx,
                }
                j['audioPath'] = dest_m4a
                j['status'] = 'need_asr'
                j['stage'] = '需要 macOS 端侧语音识别兜底'
                j['progress'] = 0.50
                j['message'] = '音轨已就绪，正在调用 macOS 英文语音识别生成逐句字幕…'
    except Exception as e:  # noqa
        local_import._set(job_id, status='error', stage='本地视频导入失败', message=str(e)[:360])


# ------------------------------------------------------------------ 阶段 4：后台全量补齐队列

def get_enrichment_statuses(app_mod, vid=None):
    out = {}
    targets = [vid] if vid else list(app_mod.CUSTOM_IDS)
    for cid in targets:
        v = app_mod.STATE['videos'].get(cid)
        if not isinstance(v, dict):
            continue
        if v.get('sourceType') != 'local_video' and not v.get('enrichmentStatus'):
            continue
        total, zh_done, lessons_done = _compute_enrichment_counts(v)
        st = dict(v.get('enrichmentStatus') or {})
        st.setdefault('state', 'ready_full' if (total > 0 and zh_done >= total and lessons_done >= total) else 'paused')
        st['zhDone'] = zh_done
        st['zhTotal'] = total
        st['lessonsDone'] = lessons_done
        st['lessonsTotal'] = total
        st.setdefault('mindMapReady', True)
        with ENRICH_LOCK:
            ctrl = ENRICH_CTRL.get(cid) or {}
            st['running'] = bool(ctrl.get('running'))
            if ctrl.get('current_section'):
                st['currentSection'] = int(ctrl['current_section'])
        out[cid] = st
    return out


def enqueue_enrichment(app_mod, vid, priority_section=0):
    v = app_mod.STATE['videos'].get(vid)
    if not isinstance(v, dict):
        return False
    with ENRICH_LOCK:
        ctrl = ENRICH_CTRL.setdefault(vid, {
            'paused': False, 'cancelled': False, 'priority_section': 0, 'running': False, 'current_section': 0,
        })
        ctrl['paused'] = False
        ctrl['cancelled'] = False
        if priority_section > 0:
            ctrl['priority_section'] = int(priority_section)
        if ctrl['running']:
            return True
        ctrl['running'] = True
    t = threading.Thread(target=_run_bg_enrichment, args=(app_mod, vid), daemon=True, name='local-video-enrich-' + vid)
    t.start()
    return True


def control_enrichment(app_mod, vid, action, section_n=0):
    v = app_mod.STATE['videos'].get(vid)
    if not isinstance(v, dict):
        raise ValueError('课程不存在：' + str(vid))
    act = str(action or '').strip().lower()
    if act == 'pause':
        with ENRICH_LOCK:
            ctrl = ENRICH_CTRL.setdefault(vid, {'paused': True, 'cancelled': False, 'priority_section': 0, 'running': False, 'current_section': 0})
            ctrl['paused'] = True
        _update_enrichment_status(v, 'paused', current_section=0)
        app_mod.persist_local_custom_courses()
        return get_enrichment_statuses(app_mod, vid).get(vid, {})
    if act in ('resume', 'retry'):
        _update_enrichment_status(v, 'enriching', current_section=0, last_error='')
        app_mod.persist_local_custom_courses()
        enqueue_enrichment(app_mod, vid, priority_section=section_n)
        return get_enrichment_statuses(app_mod, vid).get(vid, {})
    if act == 'prioritize_section':
        _update_enrichment_status(v, 'enriching', current_section=section_n, last_error='')
        enqueue_enrichment(app_mod, vid, priority_section=section_n)
        return get_enrichment_statuses(app_mod, vid).get(vid, {})
    raise ValueError('不支持的控制指令：' + act)


def _run_bg_enrichment(app_mod, vid):
    try:
        v = app_mod.STATE['videos'].get(vid)
        if not isinstance(v, dict):
            return
        llm_chat = resolve_auto_llm(app_mod, for_zh=False)
        llm_zh = resolve_auto_llm(app_mod, for_zh=True)
        if not llm_chat and not llm_zh:
            _update_enrichment_status(v, 'needs_ai', current_section=0,
                                      last_error='未检测到可用 AI 模型，请配置 Ollama 或云端大模型后点击继续补齐')
            app_mod.persist_local_custom_courses()
            return

        def _should_stop():
            with ENRICH_LOCK:
                c = ENRICH_CTRL.get(vid) or {}
                return bool(c.get('paused') or c.get('cancelled'))

        # 循环直到所有小节处理完毕或被暂停
        while not _should_stop():
            secs = list(v.get('sections') or [])
            if not secs:
                break
            # 如果有插队小节，优先排在前面
            with ENRICH_LOCK:
                pri = int((ENRICH_CTRL.get(vid) or {}).get('priority_section') or 0)
            if pri > 0:
                secs.sort(key=lambda s: (0 if int(s.get('n') or 0) == pri else 1, int(s.get('n') or 0)))

            existing_starts = {
                int(c.get('startMs') or 0)
                for c in (v.get('aiLessons') or [])
                if isinstance(c, dict) and ((c.get('grammar') or '').strip() or (c.get('sound') or '').strip())
            }
            next_sec = None
            for sec in secs:
                sents = sec.get('sentences') or []
                need_zh = any(not (s.get('zh') or '').strip() for s in sents)
                need_ls = any(int(s.get('startMs') or 0) not in existing_starts for s in sents)
                if need_zh or need_ls:
                    next_sec = sec
                    break
            if next_sec is None:
                break

            sec_n = int(next_sec.get('n') or 0)
            with ENRICH_LOCK:
                ctrl = ENRICH_CTRL.get(vid)
                if ctrl is not None:
                    ctrl['current_section'] = sec_n
                    if ctrl.get('priority_section') == sec_n:
                        ctrl['priority_section'] = 0

            _update_enrichment_status(v, 'enriching', current_section=sec_n)
            sents = list(next_sec.get('sentences') or [])

            _translate_sentences(app_mod, v, sents, llm_zh or llm_chat)
            if _should_stop():
                break
            _update_enrichment_status(v, 'enriching', current_section=sec_n)
            app_mod.persist_local_custom_courses()

            def _on_batch(_done, _tot, _mdl):
                _update_enrichment_status(v, 'enriching', current_section=sec_n)
                _persist_course_and_override(app_mod, v)

            produced = _generate_lessons_for_sentences(
                v, sents, llm_chat or llm_zh, on_batch=_on_batch, check_stop=_should_stop)
            if _should_stop():
                break
            # 若整节既无翻译进展也无精讲进展（例如 LLM 持续报错），避免死循环
            if produced == 0 and any(int(s.get('startMs') or 0) not in {int(c.get('startMs') or 0) for c in (v.get('aiLessons') or [])} for s in sents):
                _update_enrichment_status(v, 'failed', current_section=sec_n,
                                          last_error='第 %d 节 AI 语法精讲生成未返回有效结果，请检查模型配置后重试' % sec_n)
                _persist_course_and_override(app_mod, v)
                return

        if _should_stop():
            with ENRICH_LOCK:
                cancelled = bool((ENRICH_CTRL.get(vid) or {}).get('cancelled'))
            if not cancelled:
                _update_enrichment_status(v, 'paused', current_section=0)
                app_mod.persist_local_custom_courses()
            return

        total, zh_done, lessons_done = _compute_enrichment_counts(v)
        final_state = 'ready_full' if (total > 0 and zh_done >= total and lessons_done >= total) else 'paused'
        _update_enrichment_status(v, final_state, current_section=0)
        _persist_course_and_override(app_mod, v)
        log('后台全量补齐完成：%s（中文 %d/%d，语法精讲 %d/%d）' % (vid, zh_done, total, lessons_done, total))
    except Exception as e:  # noqa
        log('后台补齐异常 %s：%s' % (vid, str(e)[:200]))
        v = app_mod.STATE['videos'].get(vid)
        if isinstance(v, dict):
            _update_enrichment_status(v, 'failed', current_section=0, last_error=str(e)[:200])
            app_mod.persist_local_custom_courses()
    finally:
        with ENRICH_LOCK:
            ctrl = ENRICH_CTRL.get(vid)
            if ctrl is not None:
                ctrl['running'] = False
                ctrl['current_section'] = 0


def resume_pending_enrichments(app_mod):
    """本机引擎启动后恢复上次未完成的本地视频后台补齐任务。"""
    for vid in list(app_mod.CUSTOM_IDS):
        v = app_mod.STATE['videos'].get(vid)
        if not isinstance(v, dict) or v.get('sourceType') != 'local_video':
            continue
        st = (v.get('enrichmentStatus') or {}).get('state') or ''
        if st == 'enriching':
            log('恢复未完成的本地视频后台补齐：%s' % vid)
            enqueue_enrichment(app_mod, vid)


# ------------------------------------------------------------------ 路径更新与安全删除

def update_video_path(app_mod, vid, new_path):
    v = app_mod.STATE['videos'].get(vid)
    if not isinstance(v, dict):
        raise ValueError('课程不存在：' + str(vid))
    clean = os.path.abspath(os.path.expanduser(str(new_path or '').strip()))
    if not clean or not os.path.isfile(clean):
        raise ValueError('目标视频文件不存在：' + clean)
    ext = os.path.splitext(clean)[1].lower()
    if ext not in ALLOWED_VIDEO_EXTS:
        raise ValueError('仅支持绑定 MP4 / MOV / M4V 视频文件')
    v['localVideoPath'] = clean
    v['videoMime'] = video_mime_for(clean)
    v['noOriginalVideo'] = False
    try:
        v['fileSizeBytes'] = os.path.getsize(clean)
    except OSError:
        pass
    app_mod.persist_local_custom_courses()
    return {'ok': True, 'videoId': vid, 'localVideoPath': clean, 'videoMime': v['videoMime']}


def delete_local_course(app_mod, vid, delete_video_file=False):
    v = app_mod.STATE['videos'].get(vid)
    if not isinstance(v, dict):
        raise ValueError('课程不存在：' + str(vid))
    if not (v.get('customLocal') or str(vid).startswith('imp_')):
        raise ValueError('仅支持删除用户自定义导入的课程')

    # 先停止可能运行中的后台补齐
    with ENRICH_LOCK:
        ctrl = ENRICH_CTRL.setdefault(vid, {'paused': True, 'cancelled': True, 'priority_section': 0, 'running': False, 'current_section': 0})
        ctrl['paused'] = True
        ctrl['cancelled'] = True

    deleted_video = False
    vp = str(v.get('localVideoPath') or '').strip()
    if delete_video_file and vp and os.path.isfile(vp):
        if not is_managed_video_path(vp, app_mod.LOCAL_DATA_DIR):
            raise ValueError('安全保护：拒绝删除非受管视频目录中的文件')
        try:
            os.remove(vp)
            deleted_video = True
        except OSError as e:
            raise RuntimeError('删除视频文件失败：' + str(e))

    # 清理内部派生文件（音轨、封面、旧缓存视频）
    if app_mod.LOCAL_DATA_DIR:
        for rel_dir, exts in (
            ('media', ('.m4a', '.mp4', '.m4s')),
            ('covers', ('.jpg', '.jpeg', '.png', '.webp')),
            ('video', ('.mp4', '.mov', '.m4v')),
        ):
            for ext in exts:
                fp = os.path.join(app_mod.LOCAL_DATA_DIR, rel_dir, vid + ext)
                if os.path.isfile(fp):
                    try:
                        os.remove(fp)
                    except OSError:
                        pass

    with app_mod.MEDIA_LOCK:
        app_mod.STATE['videos'].pop(vid, None)
        if vid in app_mod.VIDEO_IDS:
            app_mod.VIDEO_IDS.remove(vid)
        if vid in app_mod.CUSTOM_IDS:
            app_mod.CUSTOM_IDS.remove(vid)
        app_mod.LOCAL_MEDIA.pop(vid, None)
    app_mod.persist_local_custom_courses()

    # 同步从 course_overrides.json 移除
    try:
        import material_studio
        with material_studio.OVERRIDES_LOCK:
            fp = material_studio._overrides_file(app_mod)
            if os.path.isfile(fp):
                with open(fp, 'r', encoding='utf-8') as f:
                    data = json.load(f)
                items = data.get('items') if isinstance(data, dict) else {}
                if isinstance(items, dict) and vid in items:
                    items.pop(vid, None)
                    tmp = fp + '.tmp'
                    with open(tmp, 'w', encoding='utf-8') as f:
                        json.dump({'items': items}, f, ensure_ascii=False, separators=(',', ':'))
                    os.replace(tmp, fp)
            material_studio.OVERRIDES['ids'].discard(vid)
    except Exception:
        pass

    return {'ok': True, 'videoId': vid, 'deletedVideoFile': deleted_video}
