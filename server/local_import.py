#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""本机独立引擎专用：自定义链接（YouTube / B站）导入流水线。

仅在 server/app.py 以 --local-mac 启动时挂载；公网电视服务端绝不开放此模块，避免暴露开放代理解析接口。
字幕优先走平台人工 CC / 自动字幕（json3 + ASR 词级对齐 + DP 整句切分）；
B 站等无英文字幕链接回退「下载本地音频 → macOS SpeechTranscriber 分片识别 → 回传词时间轴 → 整句装配」。
"""
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import uuid

JOBS = {}
JOBS_LOCK = threading.Lock()
CFG = {}


def init(cfg):
    """cfg 由 app.py 注入：F、media_dir、subs_dir、on_course_ready(v, audio_path, is_bili)。"""
    CFG.update(cfg)


def normalize_target(raw):
    s = (raw or '').strip()
    if not s:
        raise ValueError('请粘贴视频链接（YouTube 或哔哩哔哩）')
    if re.match(r'^BV[0-9A-Za-z]{10}$', s):
        return 'bilibili', 'https://www.bilibili.com/video/' + s
    if re.match(r'^[A-Za-z0-9_-]{11}$', s):
        return 'youtube', 'https://www.youtube.com/watch?v=' + s
    if not re.match(r'^https?://', s, re.I):
        s = 'https://' + s
    host = (s.split('/')[2] or '').lower() if '/' in s[8:] else ''
    if 'bilibili.com' in host or 'b23.tv' in host:
        return 'bilibili', s
    if 'youtube.com' in host or 'youtu.be' in host:
        return 'youtube', s
    raise ValueError('暂只支持 YouTube（youtube.com / youtu.be）或哔哩哔哩（bilibili.com / b23.tv）链接，收到：' + s[:120])


def _public_job(j):
    if not j:
        return None
    return {
        'jobId': j['jobId'],
        'status': j['status'],
        'stage': j.get('stage', ''),
        'progress': round(float(j.get('progress', 0.0)), 3),
        'message': j.get('message', ''),
        'videoId': j.get('videoId', ''),
        'title': j.get('title', ''),
        'needAsr': j['status'] == 'need_asr',
        'audioPath': j.get('audioPath', '') if j['status'] == 'need_asr' else '',
        'alreadyExists': bool(j.get('alreadyExists', False)),
    }


def get_job(job_id):
    with JOBS_LOCK:
        j = JOBS.get(job_id)
        return _public_job(j)


def get_audio_path(job_id):
    with JOBS_LOCK:
        j = JOBS.get(job_id)
        if not j or j.get('status') != 'need_asr':
            return None
        return j.get('audioPath')


# ---------------------------------------------------------------- 封面本地化


COVER_LOCK = threading.Lock()
IMG_MIMES = {
    '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png',
    '.webp': 'image/webp', '.gif': 'image/gif',
}


def covers_dir():
    p = CFG.get('covers_dir') or os.path.join(os.path.dirname(CFG['media_dir']), 'covers')
    os.makedirs(p, exist_ok=True)
    return p


def image_mime_for(path):
    ext = os.path.splitext(path)[1].lower()
    return IMG_MIMES.get(ext, 'image/jpeg')


def find_local_cover(vid):
    if not re.match(r'^[A-Za-z0-9_-]+$', vid or ''):
        return None
    for ext in ('.jpg', '.png', '.webp'):
        p = os.path.join(covers_dir(), vid + ext)
        if os.path.isfile(p) and os.path.getsize(p) > 1024:
            return p
    return None


def _download_image(url, dest_base, referer=''):
    import urllib.request
    headers = {
        'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
                      '(KHTML, like Gecko) Chrome/131.0 Safari/537.36',
        'Accept': 'image/avif,image/webp,image/*,*/*;q=0.8',
    }
    if referer:
        headers['Referer'] = referer
    elif 'hdslb.com' in url or 'bilibili' in url:
        headers['Referer'] = 'https://www.bilibili.com/'
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=18) as r:
        data = r.read(8 * 1024 * 1024)
    if len(data) < 1024:
        return None
    if data[:2] == b'\xff\xd8':
        ext = '.jpg'
    elif data[:8] == b'\x89PNG\r\n\x1a\n':
        ext = '.png'
    elif data[:4] == b'RIFF' and data[8:12] == b'WEBP':
        ext = '.webp'
    else:
        return None
    dest = dest_base + ext
    with open(dest, 'wb') as f:
        f.write(data)
    return dest


def ensure_cover_file(vid, remote_hint='', custom_url=''):
    """确保课程封面落盘到 covers/<vid>.<ext>；本地已有直接返回，缺失时从远程/yt-dlp 补齐。"""
    cached = find_local_cover(vid)
    if cached:
        return cached
    with COVER_LOCK:
        cached = find_local_cover(vid)
        if cached:
            return cached
        raw_id = vid[4:] if vid.startswith('imp_') else vid
        is_bili = vid.startswith('imp_BV') or raw_id.startswith('BV') or 'bilibili' in (custom_url or '')
        dest_base = os.path.join(covers_dir(), vid)
        cands = []
        if remote_hint and remote_hint.startswith('http') and '/vi/imp_' not in remote_hint:
            cands.append(remote_hint)
        if not is_bili:
            cands.append('https://i.ytimg.com/vi/%s/mqdefault.jpg' % raw_id)
            cands.append('https://i.ytimg.com/vi/%s/hqdefault.jpg' % raw_id)
        for u in cands:
            try:
                got = _download_image(u, dest_base)
                if got:
                    return got
            except Exception as e:  # noqa
                log_line = '封面候选下载失败 %s: %s' % (vid, str(e)[:120])
                sys.stderr.write(log_line + '\n')
        # B站封面 URL 失效或缺失时：优先走 B站公开 view API 取 pic（快），再用内置 yt-dlp 兜底
        if is_bili and (custom_url or raw_id.startswith('BV')):
            import urllib.request
            m_bv = re.search(r'(BV[0-9A-Za-z]{10})', custom_url or '') or re.search(r'(BV[0-9A-Za-z]{10})', vid)
            if m_bv:
                try:
                    api = 'https://api.bilibili.com/x/web-interface/view?bvid=' + m_bv.group(1)
                    req = urllib.request.Request(api, headers={
                        'User-Agent': 'Mozilla/5.0', 'Referer': 'https://www.bilibili.com/'})
                    with urllib.request.urlopen(req, timeout=12) as r:
                        obj = json.loads(r.read().decode('utf-8', 'replace'))
                    pic = ((obj.get('data') or {}).get('pic') or '').strip()
                    if pic.startswith('http'):
                        got = _download_image(pic, dest_base, referer='https://www.bilibili.com/')
                        if got:
                            return got
                except Exception:  # noqa
                    pass
            page = custom_url or ('https://www.bilibili.com/video/' + raw_id)
            try:
                rc, out_l, _ = _run_cmd(
                    _ytdlp_cmd() + ['--skip-download', '--print', 'thumbnail', page],
                    covers_dir(), timeout=45)
                for line in reversed(out_l):
                    u = line.strip()
                    if u.startswith('http'):
                        got = _download_image(u, dest_base, referer='https://www.bilibili.com/')
                        if got:
                            return got
            except Exception:  # noqa
                pass
    return None


def start_import(raw_url):
    kind, url = normalize_target(raw_url)
    job_id = uuid.uuid4().hex[:12]
    with JOBS_LOCK:
        # 简单容量控制：只保留最近 30 个任务
        for old in list(JOBS.keys())[:-30]:
            JOBS.pop(old, None)
        JOBS[job_id] = {
            'jobId': job_id, 'status': 'running', 'stage': '校验链接', 'progress': 0.02,
            'message': '准备解析链接…', 'videoId': '', 'title': '', 'kind': kind, 'url': url,
        }
    threading.Thread(target=_run_fetch, args=(job_id,), daemon=True, name='custom-import-' + job_id).start()
    return job_id, url


def _set(job_id, **kw):
    with JOBS_LOCK:
        j = JOBS.get(job_id)
        if j is not None:
            j.update(kw)


def _ytdlp_cmd():
    # 直接复用当前内嵌 Python 解释器跑 -m yt_dlp，避免 PATH / shebang 依赖
    return [sys.executable, '-m', 'yt_dlp', '--no-warnings', '--no-playlist', '--no-update']


def _run_cmd(cmd, cwd, timeout, stage_cb=None):
    env = dict(os.environ)
    env['PYTHONDONTWRITEBYTECODE'] = '1'
    env.setdefault('DENO_NO_UPDATE_CHECK', '1')
    p = subprocess.Popen(cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
    out_lines, err_lines = [], []

    def _drain(pipe, store):
        try:
            for raw in pipe:
                s = raw.decode('utf-8', 'replace').strip()
                if s:
                    store.append(s)
                    del store[:-40]
                    if stage_cb:
                        stage_cb(s)
        except Exception:
            pass

    t_out = threading.Thread(target=_drain, args=(p.stdout, out_lines), daemon=True)
    t_err = threading.Thread(target=_drain, args=(p.stderr, err_lines), daemon=True)
    t_out.start()
    t_err.start()
    t_out.join(timeout=timeout)
    if t_out.is_alive():
        p.kill()
        raise RuntimeError('解析超时（超过 %d 秒），请检查网络或代理设置' % timeout)
    t_err.join(timeout=5)
    p.wait(timeout=10)
    return p.returncode, out_lines, err_lines


def _slim_meta(info):
    dur = info.get('duration') or 0
    try:
        dur_sec = max(1, int(round(float(dur))))
    except Exception:
        dur_sec = 0
    chaps = []
    for ch in (info.get('chapters') or []):
        if isinstance(ch, dict):
            chaps.append({'title': ch.get('title') or '', 'start_time': ch.get('start_time') or 0,
                          'end_time': ch.get('end_time') or 0})
    return {
        'id': str(info.get('id') or ''),
        'title': info.get('title') or str(info.get('id') or '自定义课程'),
        'channel': info.get('channel') or info.get('uploader') or '自定义导入',
        'uploader': info.get('uploader') or info.get('channel') or '自定义导入',
        'duration': dur_sec,
        'view_count': int(info.get('view_count') or 0),
        'upload_date': str(info.get('upload_date') or ''),
        'thumbnail': info.get('thumbnail') or '',
        'description': info.get('description') or '',
        'categories': info.get('categories') or ['自定义课程'],
        'tags': info.get('tags') or [],
        'chapters': chaps,
        'language': info.get('language') or 'en',
    }


def _find_human_sub(work, raw_vid, F):
    hp = F.human_sub_path(work, raw_vid)
    if hp and os.path.exists(hp):
        return hp
    # 兜底：任何平台字幕 json3（排除 en-orig 纯自动对齐流）
    for p in sorted(glob.glob(os.path.join(work, raw_vid + '*.json3'))):
        if not p.endswith('.en-orig.json3'):
            return p
    return None


def _download_local_audio(job_id, work, raw_vid, vid, url):
    _set(job_id, status='running', stage='下载课程音频到本机', progress=0.42,
         message='正在把原声音频保存到本机（之后离线也能练）…')
    tmp_dir = os.path.join(work, 'audio_dl')
    os.makedirs(tmp_dir, exist_ok=True)
    dest = os.path.join(CFG['media_dir'], vid + '.m4a')

    last_err = ''
    for selector in ('bestaudio[ext=m4a]/bestaudio[ext=mp4]', 'bestaudio'):
        out_tpl = os.path.join(tmp_dir, raw_vid + '.%(ext)s')
        cmd = _ytdlp_cmd() + [
            '--retries', '3', '--extractor-retries', '2', '--socket-timeout', '25',
            '-f', selector, '--force-overwrites', '-o', out_tpl, url,
        ]
        prog_re = re.compile(r'\[download\]\s+(\d+(?:\.\d+)?)%')

        def _prog(line):
            nonlocal_prog = prog_re.search(line)
            if nonlocal_prog:
                pct = float(nonlocal_prog.group(1)) / 100.0
                _set(job_id, progress=min(0.78, 0.42 + pct * 0.36),
                     message='下载音频中 %d%%' % int(pct * 100))

        try:
            rc, out_l, err_l = _run_cmd(cmd, tmp_dir, timeout=600, stage_cb=_prog)
        except Exception as e:  # noqa
            last_err = str(e)
            continue
        if rc == 0:
            cands = []
            for ext in ('.m4a', '.mp4', '.m4s', '.webm', '.mkv'):
                cands.extend(glob.glob(os.path.join(tmp_dir, raw_vid + '*' + ext)))
            cands = [p for p in cands if os.path.isfile(p) and os.path.getsize(p) > 32_768
                     and not p.endswith('.part')]
            if cands:
                src = sorted(cands, key=lambda p: 0 if p.endswith('.m4a') else 1)[0]
                if not src.endswith(('.m4a', '.mp4', '.m4s')):
                    # AVPlayer 需要 MP4 家族容器；非 m4a/mp4 兜底失败并明确提示
                    last_err = '下载到的音频容器不是 MP4/M4A（%s），本机原生播放器无法直接解码' % os.path.splitext(src)[1]
                    continue
                os.makedirs(os.path.dirname(dest), exist_ok=True)
                os.replace(src, dest)
                return dest
            last_err = '音频文件下载后未找到有效文件'
        else:
            last_err = '；'.join(err_l[-2:])[:260] or ('yt-dlp rc=%d' % rc)
    raise RuntimeError('音频下载失败：' + last_err)


def _whisper_build_video(job_id, vid, slim, audio_path, is_bili, url, F):
    """用本机 faster-whisper 模型识别自然句与词级时间，再走新整句切分装配。"""
    import whisper_local
    import subtitle_pipeline as sp
    _set(job_id, status='running', stage='本机 Whisper 模型转写中', progress=0.88,
         message='正在用本机 faster-whisper 模型识别英文字幕与词级时间（全程离线，不经过云端）…')
    evs, w_asr, info = whisper_local.transcribe_words(CFG, F, audio_path, allow_install=True)
    sents = sp.build_sentences(evs, w_asr, F)
    v = sp.assemble_video(F, vid, slim, sents, captions_kind='本机 Whisper 识别', caption_source='faster-whisper-medium')
    if v:
        v['coverRemoteUrl'] = slim.get('coverRemoteUrl') or ''
        v['captionVersion'] = 2
    return v


def _youtube_captions_build_video(job_id, vid, raw_vid, slim, F):
    """YouTube 优先取人工 CC 原声字幕 + 自动字幕词级时间轴局部对齐。"""
    import yt_subtitles
    import subtitle_pipeline as sp
    work = os.path.join(CFG['subs_dir'], job_id)
    os.makedirs(work, exist_ok=True)
    proxy_url = os.environ.get('HTTPS_PROXY') or os.environ.get('https_proxy') or ''
    _set(job_id, status='running', stage='获取 YouTube 原声字幕', progress=0.86,
         message='正在通过 YouTube Transcript 接口获取人工 CC 原声字幕与词级时间轴…')
    cap = yt_subtitles.fetch_youtube_captions(raw_vid, work, F, proxy_url=proxy_url)
    human, asr = cap.get('human_events') or [], cap.get('asr_words') or []
    if human and cap.get('has_human') and len(human) >= 3:
        sents = sp.build_sentences(human, asr, F)
        v = sp.assemble_video(F, vid, slim, sents, captions_kind='YouTube 人工 CC', caption_source=cap.get('source') or 'youtube-transcript-api')
        if v and v.get('totalSentences', 0) >= 3:
            v['coverRemoteUrl'] = slim.get('coverRemoteUrl') or ''
            v['captionVersion'] = 2
            return v, cap
    # 有人工 CC 但条数很少时也试一次装配
    if human and len(human) >= 1:
        sents = sp.build_sentences(human, asr, F)
        v = sp.assemble_video(F, vid, slim, sents, captions_kind='英文字幕对齐', caption_source=cap.get('source') or 'youtube-captions')
        if v and v.get('totalSentences', 0) >= 3:
            v['coverRemoteUrl'] = slim.get('coverRemoteUrl') or ''
            v['captionVersion'] = 2
            return v, cap
    # 只有 YouTube 自动字幕时优先交给 Whisper 提升断句与准确率（调用方决定），此处返回 None
    return None, cap


def _trigger_zh_bg(v):
    cb = CFG.get('on_after_custom_ready')
    if cb:
        try:
            cb(v)
        except Exception:
            pass


def start_repair(vid, v, audio_path, is_bili, url):
    """后台重校已有自定义课程字幕：不重新下载音频，只重新拉取字幕/本地识别并重切整句。"""
    job_id = uuid.uuid4().hex[:12]
    with JOBS_LOCK:
        for old in list(JOBS.keys())[:-30]:
            JOBS.pop(old, None)
        JOBS[job_id] = {
            'jobId': job_id, 'status': 'running', 'stage': '重校字幕时间轴', 'progress': 0.12,
            'message': '正在重新获取原声字幕并重新切分整句…', 'videoId': vid, 'title': v.get('title') or '',
            'kind': 'bilibili' if is_bili else 'youtube', 'url': url or '',
        }
    threading.Thread(target=_run_repair, args=(job_id, vid, v, audio_path, is_bili, url),
                     daemon=True, name='caption-repair-' + job_id).start()
    return job_id


def repair_sync(vid, old_v, audio_path, is_bili, url, job_id=''):
    """同步执行字幕重校并写回课程库；返回新 course dict。"""
    F = CFG['F']
    slim = {k: old_v.get(k) for k in ('id', 'title', 'titleFull', 'channel', 'speaker', 'durationSec', 'chapters') if k in old_v}
    slim['duration'] = old_v.get('durationSec') or 0
    slim['title'] = old_v.get('titleFull') or old_v.get('title') or vid
    slim['uploader'] = old_v.get('channel') or ''
    slim['coverRemoteUrl'] = old_v.get('coverRemoteUrl') or ''
    raw_id = vid[4:] if vid.startswith('imp_') else vid
    m = re.search(r'(?:[?&]v=|youtu\.be/)([A-Za-z0-9_-]{11})', url or '')
    if m:
        raw_id = m.group(1)
    new_v = None
    if not is_bili:
        try:
            new_v, cap = _youtube_captions_build_video(job_id, vid, raw_id, slim, F)
        except Exception as e:  # noqa
            sys.stderr.write('[repair] YouTube 字幕拉取失败 %s: %s\n' % (vid, str(e)[:160]))
    if not new_v and audio_path and os.path.isfile(audio_path):
        new_v = _whisper_build_video(job_id or 'repair', vid, slim, audio_path, is_bili, url, F)
    if not new_v:
        raise RuntimeError('字幕重校失败：未能获取到可用字幕，本机 Whisper 也不可用')
    old_zh = {}
    for sec in (old_v.get('sections') or []):
        for s in (sec.get('sentences') or []):
            if s.get('zh'):
                old_zh[re.sub(r'\s+', ' ', s['text'].strip().lower())] = s['zh']
    for sec in new_v['sections']:
        for s in sec['sentences']:
            key = re.sub(r'\s+', ' ', s['text'].strip().lower())
            if key in old_zh:
                s['zh'] = old_zh[key]
    new_v['customLocal'] = True
    new_v['customUrl'] = url or old_v.get('customUrl') or ''
    new_v['thumbnail'] = '/api/cover/' + vid
    new_v['coverRemoteUrl'] = old_v.get('coverRemoteUrl') or ''
    CFG['on_course_ready'](new_v, audio_path, is_bili)
    _trigger_zh_bg(new_v)
    return new_v


def _run_repair(job_id, vid, old_v, audio_path, is_bili, url):
    try:
        _set(job_id, message='正在重新获取原声字幕并重新切分整句…')
        new_v = repair_sync(vid, old_v, audio_path, is_bili, url, job_id=job_id)
        _set(job_id, status='done', stage='完成', progress=1.0, videoId=vid,
             title=new_v.get('title') or '',
             message='字幕已重校完成：共 %d 句（原声对齐 + 整句切分）' % new_v['totalSentences'])
    except Exception as e:  # noqa
        _set(job_id, status='error', stage='字幕重校失败', message=str(e)[:360])


def _run_fetch(job_id):
    F = CFG['F']
    with JOBS_LOCK:
        j = JOBS.get(job_id)
        if not j:
            return
        kind, url = j['kind'], j['url']
    work = os.path.join(CFG['subs_dir'], job_id)
    os.makedirs(work, exist_ok=True)
    try:
        _set(job_id, stage='提取视频信息', progress=0.08, message='正在用内置 yt-dlp 解析视频标题与章节信息…')
        cmd = _ytdlp_cmd() + ['--retries', '2', '--extractor-retries', '2', '--socket-timeout', '20',
                              '--skip-download', '--write-info-json', '-o', '%(id)s', '--paths', work]
        if kind == 'bilibili':
            cmd += ['--write-subs']
        cmd.append(url)

        def _meta_prog(line):
            if 'Downloading' in line:
                _set(job_id, message=line[:110])

        rc, out_l, err_l = _run_cmd(cmd, work, timeout=180, stage_cb=_meta_prog)
        infos = sorted(glob.glob(os.path.join(work, '*.info.json')), key=os.path.getmtime, reverse=True)
        if not infos or not os.path.isfile(infos[0]):
            detail = '；'.join(err_l[-3:])[:280] or '未获取到视频信息'
            hint = ''
            if kind == 'youtube':
                hint = '（YouTube 需要本机网络可访问 YouTube；若处于代理环境，可在「设置 → 本机引擎」填代理地址后重试）'
            raise RuntimeError('视频信息解析失败：' + detail + hint)

        info = json.load(open(infos[0], 'r', encoding='utf-8'))
        if isinstance(info.get('entries'), list) and info['entries']:
            first = info['entries'][0]
            if isinstance(first, dict) and first.get('id'):
                info = first
        raw_vid = str(info.get('id') or os.path.basename(infos[0]).replace('.info.json', '')).strip()
        if not raw_vid:
            raise RuntimeError('未能解析出视频 ID')
        is_bili = kind == 'bilibili' or str(raw_vid).startswith('BV')
        vid = 'imp_' + raw_vid
        slim = _slim_meta(info)
        slim['id'] = vid
        title = slim['title']
        slim['coverRemoteUrl'] = slim.get('thumbnail') or ''
        _set(job_id, title=title, videoId=vid, progress=0.25, message='已获取《%s》信息' % title[:48])

        dest = _download_local_audio(job_id, work, raw_vid, vid, url)
        import subtitle_pipeline as sp

        # 1) YouTube：优先 youtube-transcript-api 人工 CC 原声字幕 + 自动字幕词级时间
        if not is_bili:
            try:
                v, cap = _youtube_captions_build_video(job_id, vid, raw_vid, slim, F)
                if v:
                    _finalize(job_id, v, dest, is_bili, url)
                    _trigger_zh_bg(v)
                    shutil.rmtree(work, ignore_errors=True)
                    return
            except Exception as e:  # noqa
                sys.stderr.write('[import] YouTube 字幕管线异常，转本机 Whisper：%s\n' % str(e)[:180])

            # YouTube 无人工 CC：用 YouTube 自动字幕 cue 再试一次（带词级时间局部对齐）
            if cap and cap.get('human_events') and cap.get('asr_words'):
                sents = sp.build_sentences(cap['human_events'], cap['asr_words'], F)
                v = sp.assemble_video(F, vid, slim, sents, captions_kind='YouTube 自动字幕对齐',
                                      caption_source=cap.get('source') or 'youtube-auto')
                if v and v.get('totalSentences', 0) >= 3:
                    v['coverRemoteUrl'] = slim.get('coverRemoteUrl') or ''
                    v['captionVersion'] = 2
                    _finalize(job_id, v, dest, is_bili, url)
                    _trigger_zh_bg(v)
                    shutil.rmtree(work, ignore_errors=True)
                    return

        # 2) B 站或 YouTube 无字幕：优先本机 Whisper（faster-whisper-medium），失败再走 macOS Speech 兜底
        try:
            v = _whisper_build_video(job_id, vid, slim, dest, is_bili, url, F)
            if v and v.get('totalSentences', 0) >= 1:
                _finalize(job_id, v, dest, is_bili, url)
                _trigger_zh_bg(v)
                shutil.rmtree(work, ignore_errors=True)
                return
        except Exception as e:  # noqa
            sys.stderr.write('[import] 本机 Whisper 转写失败，回退 macOS Speech：%s\n' % str(e)[:180])

        # 无可用字幕且 Whisper 不可用 → 交给 Mac 端侧语音识别兜底
        with JOBS_LOCK:
            j = JOBS.get(job_id)
            if j is not None:
                j['pending'] = {'vid': vid, 'slim': slim, 'is_bili': is_bili, 'url': url}
                j['status'] = 'need_asr'
                j['stage'] = '需要 macOS 端侧语音识别兜底'
                j['progress'] = 0.86
                j['audioPath'] = dest
                j['message'] = '将调用 macOS 端侧语音识别兜底生成字幕（首次请在系统弹窗允许「语音识别」权限）。'
    except Exception as e:  # noqa
        _set(job_id, status='error', stage='导入失败', message=str(e)[:360])


def _finalize(job_id, v, audio_path, is_bili, url):
    _set(job_id, status='running', stage='保存课程到本机书架', progress=0.96, message='正在写入本机语料库…')
    v['customLocal'] = True
    v['audioPlayable'] = True
    v['audioSource'] = 'bilibili' if is_bili else 'youtube'
    v['customUrl'] = url
    # 原始封面直链单独存档，对外 thumbnail 统一走本机封面服务，避免 imp_ 前缀污染 YouTube ID / 防盗链 403
    cover_hint = v.get('coverRemoteUrl') or ''
    if '/vi/imp_' in cover_hint:
        cover_hint = ''
    if cover_hint:
        v['coverRemoteUrl'] = cover_hint
    v['thumbnail'] = '/api/cover/' + v['id']
    _set(job_id, message='正在下载课程封面到本机…')
    try:
        ensure_cover_file(v['id'], cover_hint, url)
    except Exception:  # noqa
        pass
    CFG['on_course_ready'](v, audio_path, is_bili)
    _set(job_id, status='done', stage='完成', progress=1.0,
         videoId=v['id'], title=v['title'],
         message='导入完成：共 %d 句 / %d 个小节（全部带逐句字幕，可离线播放）' % (v['totalSentences'], len(v['sections'])))


def finish_asr(job_id, tokens):
    with JOBS_LOCK:
        j = JOBS.get(job_id)
        if not j:
            return False, '导入任务不存在或已过期，请重新提交链接'
        if j.get('status') != 'need_asr':
            return False, '该任务当前不在等待语音识别状态'
        j['status'] = 'running'
        j['stage'] = '装配整句与词级时间轴'
        j['progress'] = 0.92
        j['message'] = '已收到本机语音识别词序列，正在切句与标注…'
    threading.Thread(target=_run_asr_build, args=(job_id, tokens), daemon=True,
                     name='custom-asr-build-' + job_id).start()
    return True, ''


def _run_asr_build(job_id, tokens):
    F = CFG['F']
    try:
        with JOBS_LOCK:
            j = JOBS.get(job_id)
            pend = dict(j['pending']) if j and j.get('pending') else None
            audio_path = os.path.join(CFG['media_dir'], (pend['vid'] if pend else '') + '.m4a')
        if not pend:
            raise RuntimeError('任务上下文丢失，请重新导入')
        items = []
        for t in (tokens or []):
            txt = str(t.get('text') or '').strip()
            if not txt:
                continue
            try:
                s0 = int(round(float(t.get('startMs') or 0)))
                s1 = int(round(float(t.get('endMs') or (s0 + 160))))
            except Exception:
                continue
            if s1 <= s0:
                s1 = s0 + 120
            parts = txt.split()
            if not parts:
                continue
            weights = [max(1, len(re.sub(r'[^A-Za-z0-9]', '', p))) for p in parts]
            tot = sum(weights) or 1
            acc = 0
            for idx, (p, wgt) in enumerate(zip(parts, weights)):
                ps = s0 + int((s1 - s0) * (acc / tot))
                acc += wgt
                pe = s1 if idx == len(parts) - 1 else ps + max(60, (s1 - s0) // max(1, len(parts)))
                clean = F.clean_text(p)
                norm = F.normalize_word(clean)
                if not norm:
                    continue
                items.append({'w': clean, 'norm': norm, 't': ps, 'end': pe})
        items.sort(key=lambda x: x['t'])
        if len(items) < 5:
            raise RuntimeError('本机语音识别未得到有效英文词序列（可能录音过轻、非英文语音或权限被拒绝）')

        import subtitle_pipeline as sp
        # 按停顿/长度构造伪 cue 供新流水线局部对齐（词时间仍来自真实词戳，不做字符插值伪造）
        pseudo, cur = [], []
        for it in items:
            if cur and (it['t'] - cur[-1]['end'] > 650 or len(cur) >= 16 or it['t'] - cur[0]['t'] > 11000):
                st, en = cur[0]['t'], cur[-1]['end']
                pseudo.append({'start': st, 'dur': max(300, en - st), 'text': ' '.join(x['w'] for x in cur)})
                cur = []
            cur.append(it)
        if cur:
            st, en = cur[0]['t'], cur[-1]['end']
            pseudo.append({'start': st, 'dur': max(300, en - st), 'text': ' '.join(x['w'] for x in cur)})
        asr_words = sp.attach_asr_ends([{'w': it['w'], 'norm': it['norm'], 't': it['t']} for it in items])
        sents = sp.build_sentences(pseudo, asr_words, F)
        v = sp.assemble_video(F, pend['vid'], pend['slim'], sents, captions_kind='macOS 端侧语音识别',
                              caption_source='macos-speech-ondevice') if sents else None
        if not v or v.get('totalSentences', 0) < 1:
            v = _fallback_build_from_words(F, pend['vid'], pend['slim'], items)
        v['coverRemoteUrl'] = pend['slim'].get('coverRemoteUrl') or ''
        v['captionVersion'] = 2
        if pend.get('local_video') and CFG.get('on_local_video_asr_ready'):
            v['captionsKind'] = '本地视频 · macOS 语音识别'
            CFG['on_local_video_asr_ready'](job_id, v, pend['local_video'])
        else:
            _finalize(job_id, v, audio_path, pend['is_bili'], pend['url'])
            _trigger_zh_bg(v)
        subs_job_dir = os.path.join(CFG['subs_dir'], job_id)
        shutil.rmtree(subs_job_dir, ignore_errors=True)
    except Exception as e:  # noqa
        _set(job_id, status='error', stage='语音识别装配失败', message=str(e)[:360])


def _fallback_build_from_words(F, vid, meta, items):
    """极端情况下 segment_sentences 句数不足时，直接按词间隔/长度成句并保留精确词时间。"""
    chunks, cur = [], []
    for it in items:
        if cur and (len(cur) >= 11 or it['t'] - cur[-1]['t'] > 600):
            chunks.append(cur)
            cur = []
        cur.append(it)
    if cur:
        chunks.append(cur)
    secs_in = []
    for grp in chunks:
        st = max(0, grp[0]['t'] - 60)
        en = max(st + 240, grp[-1]['end'] + 40)
        text = ' '.join(x['w'] for x in grp)
        s = {
            'text': text, 'startMs': int(st), 'endMs': int(en), 'durMs': int(en - st),
            'words': [{'w': x['w'], 't': max(0, x['t'] - int(st))} for x in grp],
            '_boundary': 1,
        }
        s['changes'] = F.detect_changes(s['words'])
        s['chunks'] = F.extract_chunks(s['text'])
        secs_in.append(s)
    # 复用 build_video 的小节封装与统计结构：直接构造等价结构
    sections = []
    cur, idx = [], 1
    for s in secs_in:
        span = (s['endMs'] - cur[0]['startMs']) if cur else 0
        if cur and (len(cur) >= 6 or span >= 45000):
            sections.append(cur); idx += 1; cur = []
        cur.append(s)
    if cur:
        sections.append(cur)
    sec_out = []
    for i, sec in enumerate(sections):
        wms = F.wpm_of(sec)
        lv, basis = F.est_level(wms['wpm'], wms['stats']['longPct'], wms['stats']['avgWords'])
        sec_out.append({
            'id': '%s-%02d' % (vid, i + 1), 'n': i + 1,
            'startMs': sec[0]['startMs'], 'endMs': sec[-1]['endMs'],
            'startLabel': F.fmt_mmss(sec[0]['startMs']), 'endLabel': F.fmt_mmss(sec[-1]['endMs']),
            'durationSec': round((sec[-1]['endMs'] - sec[0]['startMs']) / 1000.0, 1),
            'sentenceCount': len(sec), 'wpm': wms['wpm'], 'level': lv, 'levelBasis': basis,
            'difficulty': '难' if wms['wpm'] >= 160 else '易', 'hardBase': '难' if wms['wpm'] >= 160 else '易',
            'changes': sorted({c['type'] for x in sec for c in x['changes']}),
            'sentences': [
                {'text': x['text'], 'startMs': x['startMs'], 'endMs': x['endMs'], 'durMs': x['durMs'],
                 'words': x['words'], 'changes': x['changes'], 'chunks': x['chunks']} for x in sec
            ],
        })
    all_w = F.wpm_of(secs_in)
    lv, basis = F.est_level(all_w['wpm'], all_w['stats']['longPct'], all_w['stats']['avgWords'])
    dur_ms = secs_in[-1]['endMs'] if secs_in else int(meta['duration']) * 1000
    dur_s = max(int(meta['duration']), int(dur_ms // 1000))
    title_full = meta.get('title') or vid
    return {
        'id': vid, 'videoId': vid, 'title': title_full[:80], 'titleFull': title_full,
        'speaker': meta.get('uploader') or '', 'channel': meta.get('channel') or '',
        'durationSec': dur_s, 'duration': F.fmt_mmss(dur_s * 1000),
        'views': meta.get('view_count') or 0, 'viewsLabel': F.human_views(meta.get('view_count') or 0),
        'uploadDate': meta.get('upload_date') or '', 'category': (meta.get('categories') or [''])[0],
        'level': lv, 'levelBasis': basis, 'wpm': all_w['wpm'],
        'longWordPct': round(all_w['stats']['longPct'], 2), 'avgWords': round(all_w['stats']['avgWords'], 1),
        'topic': '自定义课程', 'topics': ['自定义课程'],
        'thumbnail': meta.get('thumbnail') or '',
        'captionsKind': '本机语音识别', 'captionLang': 'en', 'captionSource': 'macos-speech-ondevice',
        'totalSentences': len(secs_in), 'totalSections': len(sec_out),
        'chapters': [], 'sections': sec_out, 'restSections': [],
        'stage': '初级' if lv in ('A1', 'A2') else '中级' if lv == 'B1' else '中高级' if lv == 'B2' else '高级',
    }



def _polish_asr_sentences(F, v):
    """兜底切短 ASR 长句（>12s）并按最多 6 句分节；句子起止用区间线性插值，保证严格不重叠。"""
    all_sents = []
    for sec in (v.get('sections') or []):
        for s in (sec.get('sentences') or []):
            all_sents.append(s)
    if not all_sents:
        return v
    total_ms = int(round(float(v.get('durationSec') or 0) * 1000)) or 0
    sent_objs = []
    for s in all_sents:
        st, en = int(s['startMs']), max(int(s['startMs']) + 200, int(s['endMs']))
        txt_full = s['text'].strip()
        ws = [w['w'] for w in (s.get('words') or [])] or txt_full.split()
        span = en - st
        k = 1
        if span > 12000:
            k = max(2, int(span // 10000) + (1 if span % 10000 > 4000 else 0))
            k = min(k, max(1, len(ws) // 5))
        per = max(1, (len(ws) + k - 1) // k)
        groups = [ws[i:i + per] for i in range(0, len(ws), per)] or [[txt_full]]
        kk = len(groups)
        prev_en = None
        for j, gw in enumerate(groups):
            gst = st + (span * j) // kk
            gen = st + (span * (j + 1)) // kk if j < kk - 1 else en
            if prev_en is not None:
                gst = max(gst, prev_en)
            if total_ms > 0:
                gen = min(gen, total_ms)
            gen = max(gst + 200, gen)
            txt = ' '.join(gw).strip()
            if txt:
                for idx, ch in enumerate(txt):
                    if ch.isalpha():
                        txt = txt[:idx] + txt[idx].upper() + txt[idx + 1:]
                        break
                if txt[-1] not in '.?!':
                    txt += '.'
            words = [{'w': w, 't': gst + ((gen - gst) * m) // max(1, len(gw))} for m, w in enumerate(gw)]
            s_new = {
                'text': txt, 'startMs': gst, 'endMs': gen, 'durMs': gen - gst,
                'words': words,
                'changes': F.detect_changes(words),
                'chunks': F.extract_chunks(txt),
            }
            sent_objs.append(s_new)
            prev_en = gen

    buckets = [sent_objs[i:i + 6] for i in range(0, len(sent_objs), 6)]
    if len(buckets) >= 2 and len(buckets[-1]) == 1 and len(buckets[-2]) < 9:
        last = buckets.pop()
        buckets[-1].extend(last)
    tmpl = (v.get('sections') or [{}])[0]
    vid = v.get('id') or v.get('videoId') or 'imp'
    new_secs = []
    for idx, b in enumerate(buckets):
        sec = dict(tmpl)
        st, en = b[0]['startMs'], b[-1]['endMs']
        wc = sum(len(x['words']) for x in b)
        sec.update({
            'id': f"{vid}-{idx+1:02d}", 'n': idx + 1,
            'startMs': st, 'endMs': en,
            'startLabel': F.fmt_mmss(st), 'endLabel': F.fmt_mmss(en),
            'durationSec': round((en - st) / 1000.0, 1),
            'sentenceCount': len(b),
            'wpm': int(round(wc * 60000.0 / max(1000, en - st))),
            'changes': sorted({c['type'] for s in b for c in (s.get('changes') or [])}),
            'sentences': b,
        })
        new_secs.append(sec)
    v['sections'] = new_secs
    v['totalSections'] = len(new_secs)
    v['totalSentences'] = len(sent_objs)
    v['restSections'] = []
    return v
