#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""YouTube 字幕获取：优先 youtube-transcript-api（直接走 YouTube 网页 transcript 同源接口），
兜底 yt-dlp 人工字幕 json3；中文翻译轨 YouTube tlang 接口常 429，中文统一交给本机 Ollama 翻译更稳定。
"""
import json
import os
import time
import urllib.parse

import subtitle_pipeline as sp


def _make_session(proxy_url=''):
    import requests
    s = requests.Session()
    if proxy_url:
        s.trust_env = False
        s.proxies = {'http': proxy_url, 'https': proxy_url}
    else:
        # 直连时忽略 shell 遗留代理变量，避免指向失效端口
        s.trust_env = False
    s.headers.update({'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36'})
    return s


def _get_json3(session, url, timeout=25, retries=3):
    u = url
    if 'fmt=' not in u:
        u += ('&' if '?' in u else '?') + 'fmt=json3'
    last_err = ''
    for attempt in range(retries):
        try:
            r = session.get(u, timeout=timeout)
            if r.status_code == 200 and r.text.strip().startswith('{'):
                return r.json()
            last_err = 'HTTP %s' % r.status_code
            if r.status_code in (429, 403):
                time.sleep(1.5 * (attempt + 1))
                continue
            return None
        except Exception as e:  # noqa
            last_err = str(e)[:120]
            time.sleep(1.0)
    return None


def _events_from_json3_dict(d, F):
    raw = []
    for e in (d or {}).get('events') or []:
        segs = e.get('segs') or []
        if not segs:
            continue
        txt = ''.join(s.get('utf8', '') for s in segs)
        if not txt.strip():
            continue
        # 排除滚动自动字幕双行窗口（带非零 tOffsetMs 的句子不当作人工离散 cue）
        raw.append((int(e.get('tStartMs') or 0), int(e.get('dDurationMs') or 0), txt, None, e.get('aAppend')))
    cues = sp.build_cues_from_raw(raw, F)
    return [{'start': c['start'], 'dur': c['dur'], 'text': c['text']} for c in cues]


def fetch_youtube_captions(video_id, work_dir, F, proxy_url='', timeout=30):
    """返回 dict：
    { ok, has_human, human_events, asr_words, source, lang, error }
    human_events 为清洗后的离散 cue；asr_words 为 [{w,norm,t,end}] 绝对毫秒词流。
    """
    os.makedirs(work_dir, exist_ok=True)
    result = {'ok': False, 'has_human': False, 'human_events': [], 'asr_words': [], 'source': '', 'lang': 'en', 'error': ''}
    session = _make_session(proxy_url)
    try:
        from youtube_transcript_api import YouTubeTranscriptApi
        api = YouTubeTranscriptApi(http_client=session)
        tl = api.list(video_id)
    except Exception as e:  # noqa
        result['error'] = 'youtube-transcript-api 列字幕失败：%s' % str(e)[:200]
        tl = None

    if tl is not None:
        # 1) 人工英文原声轨
        man = None
        for codes in (['en'], ['en-US', 'en-GB', 'en-AU', 'en-CA'], ['en-orig']):
            try:
                man = tl.find_manually_created_transcript(codes)
                break
            except Exception:  # noqa
                continue
        if man is not None:
            d = _get_json3(session, man._url)
            human_events = []
            if d:
                human_events = _events_from_json3_dict(d, F)
                json.dump(d, open(os.path.join(work_dir, video_id + '.human.json3'), 'w'), ensure_ascii=False)
            if not human_events:
                try:
                    f = man.fetch()
                    human_events = [{'start': int(round(x.start * 1000)), 'dur': int(round(x.duration * 1000)), 'text': x.text}
                                    for x in f.snippets]
                    human_events = [{'start': c['start'], 'dur': c['dur'], 'text': c['text']}
                                    for c in sp.cues_from_snippets(human_events, F)]
                except Exception as e:  # noqa
                    result['error'] = '人工字幕读取失败：%s' % str(e)[:120]
            if human_events:
                result['human_events'] = human_events
                result['has_human'] = True
                result['lang'] = man.language_code
                result['source'] = 'youtube-transcript-api:人工CC(%s)' % man.language_code

        # 2) 自动字幕词级时间轴（用于给人工 CC 精确对时）
        asr_tr = None
        for codes in (['en'], ['en-US', 'en-GB'], ['en-orig']):
            try:
                asr_tr = tl.find_generated_transcript(codes)
                break
            except Exception:  # noqa
                continue
        asr_d = None
        if asr_tr is not None:
            time.sleep(0.4)  # 避免连续请求 timedtext 触发 429
            asr_d = _get_json3(session, asr_tr._url)
            if asr_d:
                json.dump(asr_d, open(os.path.join(work_dir, video_id + '.asr.json3'), 'w'), ensure_ascii=False)
                result['asr_words'] = sp.asr_words_from_json3_dict(asr_d, F)

        if not result['human_events'] and result['asr_words'] and asr_d:
            # 只有 YouTube 自动字幕：提取滚动合并后的 cue 文本（配合词级时间）
            cues = sp.build_cues_from_raw([
                (int(e.get('tStartMs') or 0), int(e.get('dDurationMs') or 0),
                 ''.join(s.get('utf8', '') for s in (e.get('segs') or [])), None, e.get('aAppend'))
                for e in asr_d.get('events', []) if e.get('segs')
            ], F)
            result['human_events'] = [{'start': c['start'], 'dur': c['dur'], 'text': c['text']} for c in cues]
            result['source'] = 'youtube-transcript-api:自动字幕(%s)' % (asr_tr.language_code if asr_tr else 'en')
            result['has_human'] = False

        if result['human_events'] or result['asr_words']:
            result['ok'] = True
            return result

    # 3) yt-dlp 兜底（人工字幕优先，不抓 en-US/en-GB 翻译副本）
    try:
        import local_import
        work2 = os.path.join(work_dir, 'ytdlp_sub')
        os.makedirs(work2, exist_ok=True)
        cmd = local_import._ytdlp_cmd() + [
            '--retries', '2', '--extractor-retries', '2', '--socket-timeout', '20',
            '--skip-download', '--write-subs', '--write-auto-subs',
            '--sub-langs', 'en,en-orig', '--sub-format', 'json3', '-o', '%(id)s', '--paths', work2,
            'https://www.youtube.com/watch?v=' + video_id,
        ]
        if proxy_url:
            cmd[2:2] = ['--proxy', proxy_url]
        local_import._run_cmd(cmd, work2, timeout=90)
        for fn in sorted(os.listdir(work2)):
            p = os.path.join(work2, fn)
            if fn.endswith('.json3') and fn != video_id + '.en-orig.json3' and ('.en.' in fn or fn == video_id + '.en.json3'):
                ev = _events_from_json3_dict(json.load(open(p, encoding='utf-8')), F)
                if ev and not result['human_events']:
                    result['human_events'] = ev
                    result['has_human'] = True
                    result['source'] = 'yt-dlp:人工CC'
        asr_p = os.path.join(work2, video_id + '.en-orig.json3')
        if os.path.isfile(asr_p) and not result['asr_words']:
            result['asr_words'] = sp.asr_words_from_json3(asr_p, F)
        if result['human_events'] or result['asr_words']:
            result['ok'] = True
    except Exception as e:  # noqa
        result['error'] = (result['error'] + ' | yt-dlp 兜底失败：' + str(e)[:120]).strip(' |')
    return result
