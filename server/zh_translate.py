#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""本机 Ollama（优先 hy-mt2 中英翻译模型）批量生成 100LS 第 2 步中文字幕，带磁盘缓存与后台任务状态。"""
import json
import os
import re
import threading
import time
import urllib.request


CACHE_LOCK = threading.Lock()
CACHE = {'data': None, 'path': ''}
ZH_JOBS = {}
ZH_LOCK = threading.Lock()


def _opener():
    # 本机 Ollama 请求绝不走系统代理
    return urllib.request.build_opener(urllib.request.ProxyHandler({}))


def _cache_file(local_data_dir):
    return os.path.join(local_data_dir, 'zh_cache.json')


def _load_cache(local_data_dir):
    p = _cache_file(local_data_dir)
    with CACHE_LOCK:
        if CACHE['data'] is not None and CACHE['path'] == p:
            return CACHE['data']
        try:
            with open(p, 'r', encoding='utf-8') as f:
                CACHE['data'] = json.load(f)
        except Exception:
            CACHE['data'] = {}
        CACHE['path'] = p
        return CACHE['data']


def _save_cache(local_data_dir):
    p = _cache_file(local_data_dir)
    with CACHE_LOCK:
        data = dict(CACHE['data'] or {})
        tmp = p + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            json.dump(data, f, ensure_ascii=False, separators=(',', ':'))
        os.replace(tmp, p)


def _cache_key(text):
    return re.sub(r'\s+', ' ', (text or '').strip().lower())


def list_ollama_models(base='http://127.0.0.1:11434'):
    b = base.rstrip('/')
    if b.endswith('/v1'):
        b = b[:-3]
    try:
        with _opener().open(b + '/api/tags', timeout=4) as r:
            obj = json.loads(r.read().decode('utf-8', 'replace'))
        return [m.get('name') or '' for m in (obj.get('models') or []) if m.get('name')]
    except Exception:
        return []


def _chat_ollama(base, model, system_prompt, user_prompt, timeout=90, max_tokens=2000):
    b = base.rstrip('/')
    if not b.endswith('/v1'):
        b = b + '/v1'
    payload = {
        'model': model,
        'messages': [
            {'role': 'system', 'content': system_prompt},
            {'role': 'user', 'content': user_prompt},
        ],
        'temperature': 0.15,
        'max_tokens': max_tokens,
        'stream': False,
        'think': False,
    }
    req = urllib.request.Request(b + '/chat/completions', data=json.dumps(payload, ensure_ascii=False).encode('utf-8'),
                                 method='POST', headers={'Content-Type': 'application/json', 'Accept': 'application/json'})
    with _opener().open(req, timeout=timeout) as r:
        obj = json.loads(r.read().decode('utf-8', 'replace'))
    return str(obj['choices'][0]['message']['content'] or '').strip()


def _parse_tagged(text, expected):
    out = {}
    for ln in (text or '').splitlines():
        m = re.match(r'^\s*\[(\d+)\]\s*(.+?)\s*$', ln.strip())
        if m:
            idx = int(m.group(1))
            if 1 <= idx <= expected:
                val = m.group(2).strip()
                if val and re.search(r'[\u4e00-\u9fff]', val):
                    out[idx - 1] = val
    return out


def translate_batch(texts, model_pref=''):
    texts = [t for t in texts]
    n = len(texts)
    if not n:
        return [], ''
    models = list_ollama_models()
    model = ''
    if model_pref and (not models or model_pref in models):
        model = model_pref
    elif 'hy-mt2:latest' in models:
        model = 'hy-mt2:latest'
    else:
        model = next((m for m in models if 'hy-mt2' in m.lower()), '') or 'qwen2.5:14b'

    prompt = '\n'.join('[%d] %s' % (i + 1, t.replace('\n', ' ')) for i, t in enumerate(texts))
    parsed_map = {}
    try:
        raw = _chat_ollama('http://127.0.0.1:11434/v1', model, '你是专业英中字幕翻译模型。只输出带 [编号] 的中文译文行，一行对应一句，不要解释。', prompt, timeout=90)
        parsed_map = _parse_tagged(raw, n)
    except Exception:
        pass

    out = [''] * n
    for i in range(n):
        if i in parsed_map:
            out[i] = parsed_map[i]
            continue
        # 只对缺失的少数句子做单句补翻，绝不因 1 句异常重跑整批 20 句
        t = texts[i]
        try:
            raw = _chat_ollama('http://127.0.0.1:11434/v1', model, '你是专业英中字幕翻译模型，只输出中文译文，不要编号、不要解释。',
                               '请把这句话翻译成简体中文：' + t, timeout=45, max_tokens=300)
            raw = re.sub(r'^\s*(?:译文|翻译|\[\d+\])[:：]?\s*', '', raw.strip())
            out[i] = raw.splitlines()[0].strip() if raw else ''
        except Exception:
            out[i] = ''
    return out, model


def apply_cached_zh(v, local_data_dir):
    """把磁盘 zh_cache 里已有的中文译文回填到课程句子的 zh 字段（只填空，不覆盖已有译文）。

    让引擎重启或换机后，已翻译过的中文字幕无需重新触发翻译任务即可在 /api/video/<id>、
    zh_status 与 100LS 第2遍就绪闸门里立即可见。
    """
    if not v or not local_data_dir:
        return 0
    cache = _load_cache(local_data_dir)
    if not cache:
        return 0
    filled = 0
    for sec in (v.get('sections') or []):
        for s in (sec.get('sentences') or []):
            if not (s.get('zh') or '').strip():
                hit = cache.get(_cache_key(s.get('text', '')))
                if hit:
                    s['zh'] = hit
                    filled += 1
    return filled


def course_zh_progress(v):
    sents = [s for sec in (v.get('sections') or []) for s in (sec.get('sentences') or [])]
    total = len(sents)
    done = sum(1 for s in sents if (s.get('zh') or '').strip())
    with ZH_LOCK:
        j = ZH_JOBS.get(v.get('id'), {})
    return {'total': total, 'done': done, 'running': bool(j.get('running')), 'model': j.get('model', ''), 'error': j.get('error', '')}


def translate_course(v, local_data_dir, persist_cb=None, force=False, model_pref='', priority_texts=None):
    """后台线程翻译一门课的所有英文字幕句；支持断点续翻（缓存 + 已有 zh）。
    priority_texts：当前学习小节的句子原文列表，优先单独成批翻译并最先落盘；若任务已在运行也会动态插队到下一批最前。
    """
    vid = v.get('id')
    pkeys = []
    for t in (priority_texts or [])[:60]:
        k = _cache_key(str(t or ''))
        if k and k not in pkeys:
            pkeys.append(k)
    with ZH_LOCK:
        cur = ZH_JOBS.get(vid)
        if cur and cur.get('running'):
            if pkeys:
                old = list(cur.get('priorityKeys') or [])
                cur['priorityKeys'] = [k for k in pkeys if k not in old] + [k for k in old if k not in pkeys]
            return False
        ZH_JOBS[vid] = {'running': True, 'done': 0, 'total': 0, 'model': model_pref, 'error': '', 'priorityKeys': list(pkeys)}

    def _run():
        try:
            # 先检查 Ollama 是否在线：离线时立即如实报错并结束，避免逐句超时后伪装「已就绪 0/N」
            if not list_ollama_models():
                with ZH_LOCK:
                    ZH_JOBS[vid]['error'] = '未检测到本机 Ollama 服务：请先打开 Ollama 应用并拉取 hy-mt2:latest 翻译模型'
                return
            cache = _load_cache(local_data_dir)
            sents = [s for sec in (v.get('sections') or []) for s in (sec.get('sentences') or [])]
            for s in sents:
                if not force and (s.get('zh') or '').strip():
                    continue
                hit = cache.get(_cache_key(s.get('text', '')))
                if hit:
                    s['zh'] = hit
            pending = [s for s in sents if not (s.get('zh') or '').strip()]
            total = len(pending)
            with ZH_LOCK:
                ZH_JOBS[vid]['total'] = total
                ZH_JOBS[vid]['done'] = 0
            remaining = list(pending)
            batch_index = 0
            while remaining:
                with ZH_LOCK:
                    cur_pkeys = list(ZH_JOBS.get(vid, {}).get('priorityKeys') or [])
                ordered = remaining
                is_priority_batch = False
                if cur_pkeys:
                    rank = {k: idx for idx, k in enumerate(cur_pkeys)}
                    pri = [s for s in remaining if _cache_key(s.get('text', '')) in rank]
                    pri.sort(key=lambda s: rank[_cache_key(s.get('text', ''))])
                    pri_ids = set(id(s) for s in pri)
                    ordered = pri + [s for s in remaining if id(s) not in pri_ids]
                    is_priority_batch = bool(pri)
                # 当前小节优先批单独成小批（<=10 句）先翻完先出字幕，不被后面几十句拖慢
                bsize = 10 if is_priority_batch else 20
                batch_sents = (pri[:bsize] if is_priority_batch else ordered[:bsize])
                batch_texts = [s['text'] for s in batch_sents]
                trans, model_used = translate_batch(batch_texts, model_pref=model_pref)
                for s, zh in zip(batch_sents, trans):
                    if zh:
                        s['zh'] = zh
                        cache[_cache_key(s['text'])] = zh
                batch_ids = set(id(s) for s in batch_sents)
                remaining = [s for s in remaining if id(s) not in batch_ids]
                batch_index += 1
                with ZH_LOCK:
                    ZH_JOBS[vid]['done'] = total - len(remaining)
                    ZH_JOBS[vid]['model'] = model_used
                # 第一批（当前小节优先批）必落盘，其余每 2 批或最后一批落盘一次
                if batch_index == 1 or batch_index % 2 == 0 or not remaining:
                    _save_cache(local_data_dir)
                    if persist_cb:
                        try:
                            persist_cb()
                        except Exception:
                            pass
            _save_cache(local_data_dir)
            if persist_cb:
                try:
                    persist_cb()
                except Exception:
                    pass
            missing_left = sum(1 for s in sents if not (s.get('zh') or '').strip())
            if missing_left > 0:
                with ZH_LOCK:
                    ZH_JOBS[vid]['error'] = '仍有 %d 句未生成中文字幕：请确认 Ollama 的 hy-mt2:latest 或 qwen2.5:14b 模型可正常输出中文' % missing_left
        except Exception as e:  # noqa
            with ZH_LOCK:
                ZH_JOBS[vid]['error'] = str(e)[:200]
        finally:
            with ZH_LOCK:
                ZH_JOBS[vid]['running'] = False

    threading.Thread(target=_run, daemon=True, name='zh-translate-' + vid).start()
    return True
