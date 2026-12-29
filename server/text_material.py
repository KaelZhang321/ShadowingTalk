#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""本机独立引擎专用：TXT / Markdown / EPUB / SRT / VTT / 本地音视频 转影子跟读听说课。

不依赖 ffmpeg：
- TTS 使用 macOS 原生 `say --data-format=LEI16@22050` 生成逐句 WAV，用 Python `wave` 读取精确采样帧数拼接；
- 统一用 `afconvert -f m4af -d aac` 输出 AVPlayer 原生可播的 .m4a；
- 本地音视频用 `afconvert` 直接抽取/转码音轨，字幕缺失时优先本机 Whisper，再回退 macOS Speech（复用 local_import 的 need_asr 通道）。
"""
import base64
import glob
import html
import os
import re
import shutil
import struct
import subprocess
import sys
import threading
import time
import uuid
import wave
import xml.etree.ElementTree as ET
import zipfile

import local_import

SAMPLE_RATE = 22050
GAP_SEC = 0.28

_ABBR = {
    'mr', 'mrs', 'ms', 'dr', 'prof', 'st', 'vs', 'etc', 'e.g', 'i.e', 'u.s', 'u.k', 'no', 'vol', 'fig', 'approx',
}


def _ts_ms(ts):
    ts = ts.strip().replace(',', '.')
    parts = ts.split(':')
    if len(parts) == 3:
        h, m, s = parts
    elif len(parts) == 2:
        h, m, s = 0, parts[0], parts[1]
    else:
        return 0
    if '.' in s:
        sec_s, frac = s.split('.', 1)
        ms = int((frac + '00')[:3])
    else:
        sec_s, ms = s, 0
    return (int(h) * 3600 + int(m) * 60 + int(sec_s)) * 1000 + ms


def parse_srt(raw):
    """解析 SRT / WebVTT 为 [{'startMs','endMs','text'}]，自动去序号、标签与备注块。"""
    s = (raw or '').lstrip('﻿').replace('\r\n', '\n').replace('\r', '\n')
    s = re.sub(r'^WEBVTT[^\n]*\n', '', s)
    blocks = re.split(r'\n\s*\n', s)
    time_re = re.compile(r'((?:\d{1,2}:)?\d{1,2}:\d{1,2}[.,]\d{1,3})\s*-->\s*((?:\d{1,2}:)?\d{1,2}:\d{1,2}[.,]\d{1,3})')
    out = []
    for b in blocks:
        lines = [ln.strip() for ln in b.split('\n') if ln.strip()]
        if not lines:
            continue
        if lines[0].upper().startswith(('NOTE', 'STYLE', 'REGION')):
            continue
        t_idx = -1
        m = None
        for i, ln in enumerate(lines[:3]):
            m = time_re.search(ln)
            if m:
                t_idx = i
                break
        if t_idx < 0 or not m:
            continue
        st, en = _ts_ms(m.group(1)), _ts_ms(m.group(2))
        text_lines = []
        for ln in lines[t_idx + 1:]:
            ln = re.sub(r'<[^>]+>', '', ln)
            ln = re.sub(r'\{[^}]*\}', '', ln)
            ln = html.unescape(ln).strip()
            if ln:
                text_lines.append(ln)
        text = re.sub(r'\s+', ' ', ' '.join(text_lines)).strip()
        # 去掉行首说话人标记 "- "
        text = re.sub(r'^[-–—]\s+', '', text)
        if text and en > st:
            out.append({'startMs': st, 'endMs': en, 'text': text})
    out.sort(key=lambda x: x['startMs'])
    # 合并重叠时间窗
    merged = []
    for c in out:
        if merged and c['startMs'] < merged[-1]['endMs']:
            merged[-1]['endMs'] = max(merged[-1]['endMs'], c['endMs'])
            if c['text'] not in merged[-1]['text']:
                merged[-1]['text'] = (merged[-1]['text'] + ' ' + c['text']).strip()
        else:
            merged.append(c)
    return merged


def _strip_html_blocks(xml_bytes):
    try:
        root = ET.fromstring(xml_bytes)
    except Exception:
        txt = xml_bytes.decode('utf-8', 'replace')
        txt = re.sub(r'<[^>]+>', ' ', txt)
        return html.unescape(txt)
    paras = []
    for el in root.iter():
        tag = el.tag.split('}')[-1].lower()
        if tag in ('p', 'h1', 'h2', 'h3', 'h4', 'li', 'blockquote', 'div'):
            t = ' '.join(''.join(el.itertext()).split())
            if t:
                paras.append(t)
    if not paras:
        t = ' '.join(''.join(root.itertext()).split())
        if t:
            paras.append(t)
    return '\n'.join(paras)


def parse_epub(data):
    """解析 EPUB（zip + container.xml + OPF spine），返回纯文本。"""
    import io
    with zipfile.ZipFile(io.BytesIO(data)) as zf:
        opf_path = 'OEBPS/content.opf'
        try:
            c_root = ET.fromstring(zf.read('META-INF/container.xml'))
            for el in c_root.iter():
                if el.tag.endswith('rootfile') and el.attrib.get('full-path'):
                    opf_path = el.attrib['full-path']
                    break
        except Exception:
            names = [n for n in zf.namelist() if n.endswith('.opf')]
            if names:
                opf_path = names[0]
        base_dir = os.path.dirname(opf_path)
        opf_root = ET.fromstring(zf.read(opf_path))
        manifest = {}
        spine = []
        for el in opf_root.iter():
            tag = el.tag.split('}')[-1]
            if tag == 'item':
                manifest[el.attrib.get('id', '')] = (el.attrib.get('href', ''), el.attrib.get('media-type', ''))
            elif tag == 'itemref':
                spine.append(el.attrib.get('idref', ''))
        texts = []
        for idref in spine:
            href, _ = manifest.get(idref, ('', ''))
            if not href:
                continue
            full = os.path.normpath(os.path.join(base_dir, href)).replace('\\', '/')
            full = full.lstrip('./')
            try:
                raw = zf.read(full)
            except KeyError:
                # 兜底按文件名匹配
                matches = [n for n in zf.namelist() if n.endswith('/' + os.path.basename(href)) or n == os.path.basename(href)]
                if not matches:
                    continue
                raw = zf.read(matches[0])
            t = _strip_html_blocks(raw)
            if t:
                texts.append(t)
        return '\n'.join(texts)


def split_plain_sentences(raw):
    """把英文/混合文本按自然句界与段落切分为适合跟读的句子列表。"""
    text = (raw or '').replace('\r\n', '\n').replace('\r', '\n')
    text = re.sub(r'[#>*`]+', ' ', text)
    paras = [re.sub(r'\s+', ' ', p).strip() for p in re.split(r'\n+', text) if p.strip()]
    candidates = []
    for p in paras:
        # 按句末标点切分（Python re 不支持变宽后顾，用句段扫描 + 缩写合并实现）
        raw_parts = re.findall(r'[^.!?]+[.!?]+["”’\)]*|[^.!?]+$', p)
        buf_p = ''
        for part in raw_parts:
            part = part.strip()
            if not part:
                continue
            last_tok = part.split()[-1].lower().rstrip('."”’')
            buf_p = (buf_p + ' ' + part).strip() if buf_p else part
            if last_tok in _ABBR:
                continue
            candidates.append(buf_p)
            buf_p = ''
        if buf_p:
            candidates.append(buf_p)
    # 处理被缩写占位符误拆的片段
    cleaned = []
    buf = ''
    for c in candidates:
        c = c.replace('∯', '.')
        buf = (buf + ' ' + c).strip() if buf else c
        words = buf.split()
        if len(words) >= 3 and re.search(r'[.!?]["”’\)]?$', buf):
            cleaned.append(buf)
            buf = ''
    if buf:
        if cleaned and len(buf.split()) < 4:
            cleaned[-1] = (cleaned[-1] + ' ' + buf).strip()
        else:
            cleaned.append(buf)
    # 超长句（>38 词）在逗号/连词处二次切分
    final = []
    for s in cleaned:
        ws = s.split()
        if len(ws) <= 38:
            final.append(s)
            continue
        chunks, cur = [], []
        for w in ws:
            cur.append(w)
            if len(cur) >= 16 and (w.endswith(',') or w.lower() in ('and', 'but', 'so', 'because', 'which')):
                chunks.append(' '.join(cur))
                cur = []
        if cur:
            if chunks and len(cur) < 5:
                chunks[-1] += ' ' + ' '.join(cur)
            else:
                chunks.append(' '.join(cur))
        final.extend(chunks)
    return final


def build_words(F, text, start_ms, end_ms):
    parts = [p for p in text.split() if p.strip()]
    span = max(120, end_ms - start_ms)
    weights = [max(1, len(re.sub(r'[^A-Za-z0-9]', '', p))) for p in parts] or [1]
    tot = sum(weights) or 1
    acc = 0
    out = []
    for i, (p, w) in enumerate(zip(parts, weights)):
        s0 = start_ms + int(span * acc / tot)
        acc += w
        s1 = end_ms if i == len(parts) - 1 else start_ms + int(span * acc / tot)
        clean = F.clean_text(p)
        out.append({'w': clean, 't': max(0, s0 - start_ms)})
    return out


def _assemble_from_timed_sentences(F, vid, title, timed_sents, captions_kind, caption_source):
    import subtitle_pipeline as sp
    sents = []
    prev_end = 0
    for s in timed_sents:
        st = max(prev_end, int(s['startMs']))
        en = max(st + 200, int(s['endMs']))
        txt = re.sub(r'\s+', ' ', str(s['text']).strip())
        if not txt:
            continue
        sents.append({
            'text': txt, 'startMs': st, 'endMs': en, 'durMs': en - st,
            'words': build_words(F, txt, st, en), 'zh': s.get('zh') or '',
        })
        prev_end = en
    if not sents:
        raise RuntimeError('没有可装配的有效句子')
    duration_sec = max(1, int((sents[-1]['endMs'] + 600) / 1000))
    slim = {'id': vid, 'title': title, 'channel': '本机导入 · 文本/字幕', 'duration': duration_sec}
    v = sp.assemble_video(F, vid, slim, sents, captions_kind=captions_kind, caption_source=caption_source)
    if not v:
        raise RuntimeError('课程装配失败')
    v['durationSec'] = duration_sec
    return v


def _say_sentence_wav(text, wav_path, voice='Samantha', rate=150):
    cmd = ['say', '-v', voice or 'Samantha', '-r', str(int(rate)), '--data-format=LEI16@22050', '-o', wav_path, text]
    r = subprocess.run(cmd, capture_output=True, timeout=60)
    if r.returncode != 0 or not os.path.isfile(wav_path):
        # 音色不存在时回退系统默认音色
        r2 = subprocess.run(['say', '-r', str(int(rate)), '--data-format=LEI16@22050', '-o', wav_path, text],
                            capture_output=True, timeout=60)
        if r2.returncode != 0:
            raise RuntimeError('macOS say 语音合成失败：' + (r.stderr.decode('utf-8', 'replace')[:160]))


def _read_wav_pcm(path):
    with wave.open(path, 'rb') as wf:
        ch, sw, sr = wf.getnchannels(), wf.getsampwidth(), wf.getframerate()
        raw = wf.readframes(wf.getnframes())
    if ch != 1:
        vals = struct.unpack('<%dh' % (len(raw) // 2), raw)
        mono = [int(sum(vals[i:i + ch]) / ch) for i in range(0, len(vals) - ch + 1, ch)]
        raw = struct.pack('<%dh' % len(mono), *mono)
    if sw != 2:
        raise RuntimeError('TTS WAV 位深非 16bit')
    if sr != SAMPLE_RATE:
        # 简单线性重采样到 SAMPLE_RATE
        n_in = len(raw) // 2
        vals = struct.unpack('<%dh' % n_in, raw)
        n_out = max(1, int(n_in * SAMPLE_RATE / sr))
        res = []
        for i in range(n_out):
            pos = i * (sr / SAMPLE_RATE)
            i0 = min(n_in - 1, int(pos))
            i1 = min(n_in - 1, i0 + 1)
            frac = pos - i0
            res.append(int(vals[i0] * (1 - frac) + vals[i1] * frac))
        raw = struct.pack('<%dh' % n_out, *res)
    return raw


def _pcm_ms(nbytes):
    return int(round(nbytes / 2.0 / SAMPLE_RATE * 1000.0))


def synthesize_timed_tts(timed_texts, dest_m4a, work_dir, voice='Samantha', rate=150, fixed_starts=False):
    """逐句 TTS 拼成单条音轨并返回精确到采样帧的 [{text,startMs,endMs}]。

    fixed_starts=True（用于 SRT 有原始时间轴场景）：尽量把每句放在原始 startMs，若上一句音频超长则顺延并回写 endMs。
    """
    os.makedirs(work_dir, exist_ok=True)
    os.makedirs(os.path.dirname(dest_m4a), exist_ok=True)
    chunks = []
    meta = []
    cursor_samples = 0
    silence = b'\x00\x00' * int(SAMPLE_RATE * GAP_SEC)
    total = max(1, len(timed_texts))
    for idx, item in enumerate(timed_texts):
        txt = item['text']
        wpath = os.path.join(work_dir, 'tts_%04d.wav' % idx)
        _say_sentence_wav(txt, wpath, voice=voice, rate=rate)
        pcm = _read_wav_pcm(wpath)
        dur_ms = _pcm_ms(len(pcm))
        if fixed_starts:
            want_ms = int(item['startMs'])
            cur_ms = _pcm_ms(cursor_samples * 2)
            if want_ms > cur_ms + 40:
                pad_ms = want_ms - cur_ms
                pad = b'\x00\x00' * int(SAMPLE_RATE * pad_ms / 1000.0)
                chunks.append(pad)
                cursor_samples += len(pad) // 2
            st_ms = _pcm_ms(cursor_samples * 2)
        else:
            st_ms = _pcm_ms(cursor_samples * 2)
        chunks.append(pcm)
        cursor_samples += len(pcm) // 2
        en_ms = st_ms + dur_ms
        meta.append({'text': txt, 'startMs': st_ms, 'endMs': en_ms})
        if idx < total - 1:
            chunks.append(silence)
            cursor_samples += len(silence) // 2
    combined_wav = os.path.join(work_dir, 'combined.wav')
    with wave.open(combined_wav, 'wb') as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SAMPLE_RATE)
        for c in chunks:
            wf.writeframes(c)
    # 22.05kHz 单声道语音 AAC 最高适用码率约 64k（128k 会被 CoreAudio afconvert 拒绝：'!dat'）
    r = subprocess.run(['afconvert', '-f', 'm4af', '-d', 'aac', '-b', '64000', combined_wav, dest_m4a],
                       capture_output=True, timeout=180)
    if r.returncode != 0 or not os.path.isfile(dest_m4a):
        raise RuntimeError('afconvert 合成 m4a 失败：' + r.stderr.decode('utf-8', 'replace')[:160])
    return meta


def start_material_import(payload):
    """创建导入任务并返回 jobId；任务进度/状态直接写入 local_import.JOBS，Mac 端复用现有轮询与 ASR 兜底。"""
    job_id = uuid.uuid4().hex[:12]
    kind = str(payload.get('kind') or 'text').strip().lower()
    title = str(payload.get('title') or '').strip() or ('导入材料 ' + time.strftime('%m-%d %H:%M'))
    voice = str(payload.get('voice') or 'Samantha').strip() or 'Samantha'
    rate = int(payload.get('rate') or 150)
    with local_import.JOBS_LOCK:
        for old in list(local_import.JOBS.keys())[:-30]:
            local_import.JOBS.pop(old, None)
        local_import.JOBS[job_id] = {
            'jobId': job_id, 'status': 'running', 'stage': '准备导入材料', 'progress': 0.05,
            'message': '正在解析材料…', 'videoId': '', 'title': title, 'kind': 'local_' + kind, 'url': '',
        }
    t = threading.Thread(target=_run_material, args=(job_id, kind, title, voice, rate, payload),
                         daemon=True, name='material-import-' + job_id)
    t.start()
    return job_id


def _run_material(job_id, kind, title, voice, rate, payload):
    F = local_import.CFG['F']
    work = os.path.join(local_import.CFG['subs_dir'], job_id)
    os.makedirs(work, exist_ok=True)
    try:
        safe_title = re.sub(r'[^\w\-]+', '_', title)[:32].strip('_') or 'text'
        vid = 'imp_t' + uuid.uuid4().hex[:9]
        slim_title = title[:90]
        local_import._set(job_id, videoId=vid, title=slim_title)

        if kind in ('text', 'epub', 'srt', 'vtt'):
            raw_text = str(payload.get('text') or '')
            srt_raw = str(payload.get('srt') or payload.get('text') or '')
            timed_texts = []
            fixed = False
            if kind in ('srt', 'vtt') or (kind == 'text' and '-->' in raw_text and srt_raw):
                cues = parse_srt(raw_text or srt_raw)
                if not cues:
                    raise ValueError('未从字幕中解析出有效时间轴（请确认是标准 SRT 或 VTT 格式）')
                # 若原始 SRT 块过大，按句号再细切
                for c in cues:
                    pieces = split_plain_sentences(c['text'])
                    if not pieces:
                        continue
                    if len(pieces) == 1:
                        timed_texts.append({'text': pieces[0], 'startMs': c['startMs']})
                    else:
                        span = max(len(pieces) * 800, c['endMs'] - c['startMs'])
                        per = span / len(pieces)
                        for k, p in enumerate(pieces):
                            timed_texts.append({'text': p, 'startMs': int(c['startMs'] + k * per)})
                fixed = True
            elif kind == 'epub':
                b64 = str(payload.get('fileBase64') or '')
                if not b64:
                    raise ValueError('EPUB 文件内容为空')
                data = base64.b64decode(b64)
                plain = parse_epub(data)
                lines = split_plain_sentences(plain)
                timed_texts = [{'text': ln} for ln in lines]
            else:
                lines = split_plain_sentences(raw_text)
                timed_texts = [{'text': ln} for ln in lines]
            if len(timed_texts) < 1:
                raise ValueError('未识别出可朗读的英文句子，请检查文本内容')
            timed_texts = timed_texts[:1200]
            local_import._set(job_id, stage='macOS 语音合成 TTS', progress=0.2,
                              message='正在用 macOS 原生语音逐句合成并精确计时（共 %d 句）…' % len(timed_texts))
            dest_m4a = os.path.join(local_import.CFG['media_dir'], vid + '.m4a')
            meta = synthesize_timed_tts(timed_texts, dest_m4a, os.path.join(work, 'tts'),
                                        voice=voice, rate=rate, fixed_starts=fixed)
            local_import._set(job_id, stage='装配整句与小节', progress=0.85, message='正在按精确音频时间轴切分整句…')
            v = _assemble_from_timed_sentences(
                F, vid, slim_title, meta,
                captions_kind='字幕转课 + TTS' if fixed else '文本转课 TTS',
                caption_source='macos-say-tts')
            v['customLocal'] = True
            v['audioPlayable'] = True
            v['audioSource'] = 'tts'
            v['noOriginalVideo'] = True
            v['customUrl'] = ''
            v['thumbnail'] = '/api/cover/' + vid
            local_import.CFG['on_course_ready'](v, dest_m4a, False)
            local_import._trigger_zh_bg(v)
            local_import._set(job_id, status='done', stage='完成', progress=1.0, videoId=vid,
                              title=v['title'],
                              message='导入完成：共 %d 句，已生成离线朗读音频（无原视频画面，纯音频跟读）' % v['totalSentences'])
            return

        if kind == 'media':
            b64 = str(payload.get('fileBase64') or '')
            fname = str(payload.get('fileName') or 'media.m4a')
            if not b64:
                raise ValueError('媒体文件数据为空')
            ext = os.path.splitext(fname)[1].lower() or '.m4a'
            src_path = os.path.join(work, 'source' + ext)
            with open(src_path, 'wb') as f:
                f.write(base64.b64decode(b64))
            dest_m4a = os.path.join(local_import.CFG['media_dir'], vid + '.m4a')
            local_import._set(job_id, stage='提取本地音轨', progress=0.25, message='正在用 afconvert 提取/转码音频…')
            r = subprocess.run(['afconvert', '-f', 'm4af', '-d', 'aac', src_path, dest_m4a],
                               capture_output=True, timeout=300)
            if r.returncode != 0 or not os.path.isfile(dest_m4a):
                raise RuntimeError('音轨提取失败（afconvert）：' + r.stderr.decode('utf-8', 'replace')[:180])
            # 若 mp4 源且 H.264，复制到 video 目录支持画面播放
            if ext == '.mp4':
                try:
                    vdir = os.path.join(os.path.dirname(local_import.CFG['media_dir']), 'video')
                    os.makedirs(vdir, exist_ok=True)
                    shutil.copyfile(src_path, os.path.join(vdir, vid + '.mp4'))
                except Exception:
                    pass

            srt_text = str(payload.get('srt') or '').strip()
            # 自动查找同目录同名 .srt（当传入路径提示时）
            srt_raw_path = str(payload.get('srtPath') or '').strip()
            if not srt_text and srt_raw_path and os.path.isfile(srt_raw_path):
                srt_text = open(srt_raw_path, 'r', encoding='utf-8', errors='replace').read()
            if srt_text:
                cues = parse_srt(srt_text)
                if not cues:
                    raise ValueError('提供的 SRT 未解析出有效字幕')
                # 对齐本地媒体真实起点：用 cue 原始 startMs（保留片头空白）
                timed = []
                prev_en = 0
                for c in cues:
                    st = max(prev_en, c['startMs'])
                    en = max(st + 250, c['endMs'])
                    timed.append({'text': c['text'], 'startMs': st, 'endMs': en})
                    prev_en = en
                v = _assemble_from_timed_sentences(F, vid, slim_title, timed, '本地音视频 + SRT', 'local-srt')
                v['customLocal'] = True
                v['audioPlayable'] = True
                v['audioSource'] = 'local'
                v['customUrl'] = ''
                v['thumbnail'] = '/api/cover/' + vid
                if v.get('customLocal') and os.path.isfile(os.path.join(os.path.dirname(local_import.CFG['media_dir']), 'video', vid + '.mp4')):
                    v.pop('noOriginalVideo', None)
                else:
                    v['noOriginalVideo'] = True
                local_import.CFG['on_course_ready'](v, dest_m4a, False)
                local_import._trigger_zh_bg(v)
                local_import._set(job_id, status='done', stage='完成', progress=1.0, videoId=vid, title=v['title'],
                                  message='导入完成：%d 句（本地音视频 + 原配字幕精确对齐）' % v['totalSentences'])
                return

            # 无 SRT：先尝试本机 Whisper
            try:
                v = local_import._whisper_build_video(job_id, vid, {'id': vid, 'title': slim_title},
                                                      dest_m4a, False, '', F)
                if v and v.get('totalSentences', 0) >= 1:
                    v['customLocal'] = True
                    v['audioSource'] = 'local'
                    v['thumbnail'] = '/api/cover/' + vid
                    v['noOriginalVideo'] = not os.path.isfile(os.path.join(os.path.dirname(local_import.CFG['media_dir']), 'video', vid + '.mp4'))
                    local_import.CFG['on_course_ready'](v, dest_m4a, False)
                    local_import._trigger_zh_bg(v)
                    local_import._set(job_id, status='done', stage='完成', progress=1.0, videoId=vid, title=v['title'],
                                      message='导入完成：Whisper 转写 %d 句' % v['totalSentences'])
                    return
            except Exception as e:
                sys.stderr.write('[material] Whisper 转写失败，转交 Mac Speech 兜底：%s\n' % str(e)[:160])

            # 回退：交给 Mac 端侧 SpeechTranscriber（复用现有 finish_asr）
            with local_import.JOBS_LOCK:
                j = local_import.JOBS.get(job_id)
                j['pending'] = {'vid': vid, 'slim': {'id': vid, 'title': slim_title}, 'is_bili': False, 'url': ''}
                j['audioPath'] = dest_m4a
                j['status'] = 'need_asr'
                j['stage'] = '需要 macOS 端侧语音识别兜底'
                j['message'] = '音轨已提取完成，正在等待本机语音识别…'
            return

        raise ValueError('不支持的导入类型：' + kind)
    except Exception as e:  # noqa
        local_import._set(job_id, status='error', stage='导入失败', message=str(e)[:360])
    finally:
        # 清理临时 TTS wav，保留必要产物
        try:
            shutil.rmtree(os.path.join(work, 'tts'), ignore_errors=True)
        except Exception:
            pass


# ---------------------------------------------------------------- 跟读留白练习包导出

def export_drill_m4a(source_m4a, items, out_dir, gap_ratio=1.3, min_gap_ms=1600):
    """把指定句子按「原句音频 + 留白（供开口跟读）」拼成 m4a 并生成同名 SRT，返回 (m4a_path, srt_path)。"""
    os.makedirs(out_dir, exist_ok=True)
    work = out_dir + '_tmp_' + uuid.uuid4().hex[:6]
    os.makedirs(work, exist_ok=True)
    stamp = time.strftime('%Y%m%d_%H%M%S')
    try:
        full_wav = os.path.join(work, 'full.wav')
        r = subprocess.run(['afconvert', '-f', 'WAVE', '-d', 'LEI16@22050', source_m4a, full_wav],
                           capture_output=True, timeout=120)
        if r.returncode != 0:
            raise RuntimeError('源音频解码失败')
        with wave.open(full_wav, 'rb') as wf:
            pcm = wf.readframes(wf.getnframes())
        chunks = []
        srt_entries = []
        cursor_ms = 0
        idx = 1
        for it in items:
            st = max(0, int(it.get('startMs') or 0))
            en = max(st + 200, int(it.get('endMs') or st + 200))
            seg = pcm[st * SAMPLE_RATE * 2 // 1000:en * SAMPLE_RATE * 2 // 1000]
            dur_ms = _pcm_ms(len(seg))
            if dur_ms < 120:
                continue
            chunks.append(seg)
            srt_entries.append((idx, cursor_ms, cursor_ms + dur_ms, it.get('text') or '', it.get('zh') or ''))
            idx += 1
            cursor_ms += dur_ms
            gap_ms = max(int(min_gap_ms), int(dur_ms * float(gap_ratio)))
            pad = b'\x00\x00' * int(SAMPLE_RATE * gap_ms / 1000)
            chunks.append(pad)
            cursor_ms += gap_ms
        if not chunks:
            raise RuntimeError('没有可导出的句子')
        out_wav = os.path.join(work, 'drill.wav')
        with wave.open(out_wav, 'wb') as wf:
            wf.setnchannels(1)
            wf.setsampwidth(2)
            wf.setframerate(SAMPLE_RATE)
            for c in chunks:
                wf.writeframes(c)
        out_m4a = os.path.join(out_dir, '跟读练习_%s_%s.m4a' % (stamp, uuid.uuid4().hex[:4]))
        out_srt = os.path.splitext(out_m4a)[0] + '.srt'
        r2 = subprocess.run(['afconvert', '-f', 'm4af', '-d', 'aac', '-b', '64000', out_wav, out_m4a],
                            capture_output=True, timeout=120)
        if r2.returncode != 0 or not os.path.isfile(out_m4a):
            raise RuntimeError('导出 m4a 失败')
        def _fmt(ms):
            h = ms // 3600000; m = (ms // 60000) % 60; s = (ms // 1000) % 60; msec = ms % 1000
            return '%02d:%02d:%02d,%03d' % (h, m, s, msec)
        with open(out_srt, 'w', encoding='utf-8') as f:
            for i, a, b, en, zh in srt_entries:
                f.write('%d\n%s --> %s\n%s\n%s\n\n' % (i, _fmt(a), _fmt(b), en, zh or ''))
        return out_m4a, out_srt
    finally:
        shutil.rmtree(work, ignore_errors=True)
