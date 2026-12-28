#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""本机 faster-whisper 运行时管理与子进程调用。

运行时与模型均放在用户私有目录，不塞进 DMG：
- 运行时：<ParrotShadowing>/asr_runtime（可用 uv pip install 自动安装 faster-whisper）
- 模型：优先复用 ~/.cache/huggingface 的 Systran/faster-whisper-medium（或 base/small）snapshot。
"""
import glob
import json
import os
import shutil
import subprocess
import sys
import threading

HERE = os.path.dirname(os.path.abspath(__file__))
MODEL_CACHE = None  # 子进程内缓存最近一次路径（跨进程由 OS 页缓存加速）

STATUS_LOCK = threading.Lock()
STATUS = {'installing': False, 'message': '', 'lastError': ''}


def default_app_support_dir():
    p = os.environ.get('PARROT_SUPPORT_DIR', '').strip()
    if p:
        return p
    return os.path.join(os.path.expanduser('~'), 'Library', 'Application Support', 'ParrotShadowing')


def runtime_dir(cfg=None):
    cfg = cfg or {}
    return cfg.get('asr_runtime_dir') or os.path.join(default_app_support_dir(), 'asr_runtime')


def runtime_ready(rt_dir):
    return (os.path.isdir(os.path.join(rt_dir, 'faster_whisper'))
            and (os.path.isdir(os.path.join(rt_dir, 'ctranslate2'))))


def find_local_model_path():
    """查找本机已缓存的 faster-whisper CTranslate2 模型目录。"""
    env_p = os.environ.get('WHISPER_MODEL_PATH', '').strip()
    if env_p and os.path.isfile(os.path.join(env_p, 'model.bin')):
        return env_p
    hub = os.path.join(os.path.expanduser('~'), '.cache', 'huggingface', 'hub')
    for repo in ('models--Systran--faster-whisper-medium', 'models--Systran--faster-whisper-small',
                 'models--Systran--faster-whisper-base'):
        snaps = sorted(glob.glob(os.path.join(hub, repo, 'snapshots', '*')))
        for s in reversed(snaps):
            if os.path.isfile(os.path.join(s, 'model.bin')) and os.path.getsize(os.path.join(s, 'model.bin')) > 50_000_000:
                return s
    return None


def find_uv():
    for p in (shutil.which('uv') or '', '/opt/homebrew/bin/uv', '/usr/local/bin/uv',
              os.path.join(os.path.expanduser('~'), '.local', 'bin', 'uv')):
        if p and os.path.isfile(p) and os.access(p, os.X_OK):
            return p
    return None


def status(cfg=None):
    rt = runtime_dir(cfg)
    mp = find_local_model_path()
    return {
        'runtimeReady': runtime_ready(rt),
        'modelReady': bool(mp),
        'modelPath': mp or '',
        'modelName': ('faster-whisper-' + mp.split('models--Systran--faster-whisper-')[-1].split('/')[0]) if mp and 'faster-whisper-' in mp else (os.path.basename(mp) if mp else ''),
        'runtimeDir': rt,
        'installing': STATUS['installing'],
        'message': STATUS['message'],
        'lastError': STATUS['lastError'],
    }


def ensure_runtime(cfg=None, allow_install=True, timeout=600):
    rt = runtime_dir(cfg)
    if runtime_ready(rt):
        return rt, ''
    if not allow_install:
        return None, '本机尚未安装 Whisper 运行时'
    uv = find_uv()
    if not uv:
        return None, '未找到 uv，无法自动安装本机 Whisper 运行时'
    with STATUS_LOCK:
        if STATUS['installing']:
            return None, 'Whisper 运行时正在后台安装中，请稍候'
        STATUS['installing'] = True
        STATUS['message'] = '正在为本机安装 Whisper 语音识别运行时（仅一次，约 180MB）…'
    try:
        os.makedirs(rt, exist_ok=True)
        r = subprocess.run(
            [uv, 'pip', 'install', '--link-mode', 'copy', '--target', rt, '--python', sys.executable,
             'faster-whisper==1.2.1', 'av>=15,<16'],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout,
            env={**os.environ, 'HF_HUB_OFFLINE': '0'},
        )
        if r.returncode == 0 and runtime_ready(rt):
            STATUS['message'] = 'Whisper 运行时安装完成'
            return rt, ''
        err = r.stderr.decode('utf-8', 'replace')[-300:]
        STATUS['lastError'] = err
        return None, 'Whisper 运行时安装失败：' + err
    except Exception as e:  # noqa
        STATUS['lastError'] = str(e)[:300]
        return None, str(e)[:300]
    finally:
        with STATUS_LOCK:
            STATUS['installing'] = False


def transcribe_words(cfg, F, audio_path, start_sec=0.0, end_sec=0.0, allow_install=False, timeout=900):
    """运行 faster-whisper 子进程，返回 (events, asr_words, info)。
    events: [{start(ms), dur(ms), text}]；asr_words: [{w,norm,t,end}]（绝对毫秒）。
    """
    mp = find_local_model_path()
    model_arg = mp or os.environ.get('WHISPER_MODEL_SIZE', 'medium')
    rt, err = ensure_runtime(cfg, allow_install=allow_install)
    if not rt:
        raise RuntimeError(err or 'Whisper 运行时不可用')
    worker = os.path.join(HERE, 'whisper_worker.py')
    if not os.path.isfile(worker):
        worker = os.path.join(os.path.dirname(HERE), 'server', 'whisper_worker.py')
    cmd = [sys.executable, worker, model_arg, audio_path, str(start_sec), str(end_sec)]
    env = dict(os.environ)
    env['PYTHONPATH'] = rt + (os.pathsep + env['PYTHONPATH'] if env.get('PYTHONPATH') else '')
    # 已缓存本地模型时纯离线识别；首次使用无缓存模型时允许从 HuggingFace 拉取模型权重（识别本身不联网）
    env['HF_HUB_OFFLINE'] = '1' if mp else '0'
    env['OMP_NUM_THREADS'] = '4'
    env['PYTHONDONTWRITEBYTECODE'] = '1'
    for k in ('HTTP_PROXY', 'HTTPS_PROXY', 'http_proxy', 'https_proxy', 'ALL_PROXY', 'all_proxy'):
        env.pop(k, None)
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout, env=env, cwd=HERE)
    if r.returncode != 0:
        tail = r.stderr.decode('utf-8', 'replace')[-400:]
        raise RuntimeError('Whisper 转写失败：' + tail)
    lines = [ln for ln in r.stdout.decode('utf-8', 'replace').splitlines() if ln.strip().startswith('{')]
    if not lines:
        raise RuntimeError('Whisper 未返回有效结果：' + r.stderr.decode('utf-8', 'replace')[-200:])
    obj = json.loads(lines[-1])
    events, asr_words = [], []
    import subtitle_pipeline as sp
    for seg in obj.get('segments') or []:
        txt = (seg.get('text') or '').strip()
        s0 = float(seg.get('start') or 0)
        s1 = max(s0 + 0.2, float(seg.get('end') or 0))
        if txt:
            events.append({'start': int(round(s0 * 1000)), 'dur': int(round((s1 - s0) * 1000)), 'text': txt})
        for w in (seg.get('words') or []):
            clean = F.clean_text(w.get('w') or '')
            norm = F.normalize_word(clean)
            if not norm or not any(c.isalnum() for c in norm):
                continue
            wt0 = int(round(float(w.get('start') or 0) * 1000))
            wt1 = int(round(float(w.get('end') or 0) * 1000))
            asr_words.append({'w': clean, 'norm': norm, 't': wt0, 'end': max(wt0 + 60, wt1)})
    asr_words.sort(key=lambda x: x['t'])
    asr_words = sp.attach_asr_ends(asr_words)
    return events, asr_words, {'model': mp, 'duration': obj.get('duration', 0)}
