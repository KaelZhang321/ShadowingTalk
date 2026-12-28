#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""为现有英语语料匹配哔哩哔哩音频源（BV / CID）。

背景：国内云服务器无法访问 YouTube，但可访问 api.bilibili.com/x/player/playurl
与哔哩哔哩音频 CDN；而 TED / TEDx / TED-Ed 等演讲在 B 站存在同内容搬运，
音频与现有逐词字幕时间轴一致，因此只需建立 YouTube ID → (bvid, cid) 映射，
服务端即可用 B 站音频代理播放，无需重复抓字幕或重新切句。

本地运行（B 站搜索 / view 接口需在国内可达网络；服务端只需 playurl + CDN）：
    python3 tools/match_bili_audio.py [--limit 84] [--delay 1.2]
输出：data/bili_audio_map.json
"""
import argparse
import html
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORPUS = os.path.join(ROOT, 'data', 'youtube_corpus.json')
OUT = os.path.join(ROOT, 'data', 'bili_audio_map.json')

UA = ('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36')
STOP = set('a an the of to in on for and or with is are was were be been by at from '
           'how what why when where who which that this it as into about your you my '
           'their its his her we they i he she not no do does did can will'.split())


def fetch(url, tries=5, timeout=15):
    """B 站 WAF 会偶发 412，指数退避重试；返回解析后的 JSON。"""
    for i in range(tries):
        try:
            req = urllib.request.Request(url, headers={
                'User-Agent': UA,
                'Referer': 'https://www.bilibili.com/',
                'Accept': 'application/json, text/plain, */*',
                'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
            })
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return json.loads(r.read().decode('utf-8', 'replace'))
        except urllib.error.HTTPError as e:
            if e.code == 412 and i + 1 < tries:
                time.sleep(2.5 * (i + 1))
                continue
            raise
        except Exception:
            if i + 1 < tries:
                time.sleep(1.5 * (i + 1))
                continue
            raise
    return {'code': -1}


def clean_title(s):
    s = re.sub(r'<[^>]+>', '', s or '')
    return html.unescape(s).strip()


def norm_tokens(s):
    s = clean_title(s).lower()
    return {w for w in re.findall(r'[a-z0-9]+', s) if len(w) > 1 and w not in STOP}


def dur_sec(s):
    try:
        parts = [int(x) for x in str(s).strip().split(':')]
        if len(parts) == 2:
            return parts[0] * 60 + parts[1]
        if len(parts) == 3:
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        return int(parts[0]) if len(parts) == 1 else 0
    except Exception:
        return 0


def search(q):
    u = ('https://api.bilibili.com/x/web-interface/search/type?search_type=video'
         '&page=1&keyword=' + urllib.parse.quote(q))
    d = fetch(u)
    if d.get('code') != 0:
        return []
    return (d.get('data') or {}).get('result') or []


def view(bvid):
    d = fetch('https://api.bilibili.com/x/web-interface/view?bvid=' + bvid)
    return (d.get('data') or {}) if d.get('code') == 0 else {}


def match_one(v, delay):
    title = clean_title(v.get('title', ''))
    # 去掉装饰性 emoji / 特殊符号；保留英文标题主串
    q = re.sub(r'[^\w\s\-:&\'\"?!()./]', ' ', title, flags=re.UNICODE)
    q = re.sub(r'\s+', ' ', q).strip()[:72]
    if len(q) < 10:
        return None
    sig = [w for w in re.findall(r'[a-z0-9]+', title.lower()) if len(w) > 1 and w not in STOP]
    short_q = ' '.join(sig[:5]) + ' TED'
    corpus_dur = int(v.get('durationSec') or 0)
    ctoks = norm_tokens(title)
    tol = max(25, int(corpus_dur * 0.08))

    cands = []
    seen = set()
    for query in (q, short_q):
        for it in search(query):
            bvid = it.get('bvid')
            if not bvid or bvid in seen:
                continue
            seen.add(bvid)
            bt = clean_title(it.get('title', ''))
            bdur = dur_sec(it.get('duration'))
            btoks = norm_tokens(bt)
            common = len(ctoks & btoks)
            cover = common / max(1, len(ctoks))
            ddiff = abs(bdur - corpus_dur) if bdur else 9999
            # 排除通用文件名 / 素材包标题（同时长易误匹配）
            if re.search(r'studio_video|\.mp4\b|anki牌组|素材包', bt, re.I) and cover < 0.80:
                continue
            if cover < 0.50 or ddiff > tol:
                continue
            # 合集/课程包通常不是单集，降权；标题含 TED 且时长接近可放宽覆盖阈值
            penalty = 0.25 if ('合集' in bt or '全集' in bt or '100场' in bt) else 0.0
            score = cover - min(ddiff / max(tol, 1), 1.0) * 0.18 - penalty
            cands.append((score, bvid, bt, bdur))
        time.sleep(delay)
        if cands:
            break

    if not cands:
        return None
    cands.sort(key=lambda x: -x[0])
    time.sleep(delay)
    for score, bvid, bt, bdur in cands[:3]:
        try:
            info = view(bvid)
        except Exception:
            time.sleep(delay)
            continue
        if not info:
            time.sleep(delay)
            continue
        pages = info.get('pages') or []
        cands2 = []
        for p in pages:
            pdur = int(p.get('duration') or 0)
            ptitle = p.get('part') or ''
            pcover = len(ctoks & norm_tokens(ptitle)) / max(1, len(ctoks))
            pdiff = abs(pdur - corpus_dur) if pdur else 9999
            if re.search(r'studio_video|\.mp4\b|anki牌组|素材包', ptitle, re.I) and pcover < 0.80:
                continue
            if pdiff <= tol and (pcover >= 0.55 or len(pages) == 1):
                cands2.append((pcover - pdiff / max(tol, 1) * 0.18, int(p['cid']), ptitle, pdur, len(pages)))
        if cands2:
            cands2.sort(key=lambda x: -x[0])
            _, cid, ptitle, pdur, npages = cands2[0]
            return {
                'bvid': bvid, 'cid': cid, 'title': ptitle, 'duration': pdur,
                'owner': (info.get('owner') or {}).get('name', ''),
                'pages': npages, 'score': round(score, 3),
            }
        time.sleep(delay)
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--limit', type=int, default=120, help='最多处理多少门 TED 系课程')
    ap.add_argument('--delay', type=float, default=1.2, help='每次请求间隔（秒，避免 412）')
    ap.add_argument('--channels', default='TED,TEDx Talks,TED-Ed', help='匹配频道（逗号分隔）')
    ap.add_argument('--retry-misses', action='store_true', help='重试此前未匹配的课程')
    args = ap.parse_args()

    corpus = json.load(open(CORPUS, encoding='utf-8'))
    channels = {x.strip().lower() for x in args.channels.split(',') if x.strip()}
    targets = [v for v in corpus['videos']
               if (v.get('channel') or '').strip().lower() in channels][:args.limit]
    print('目标课程：%d 门（频道：%s）' % (len(targets), ', '.join(sorted(channels))), flush=True)

    result = {}
    misses = []
    if os.path.exists(OUT):
        try:
            saved = json.load(open(OUT, encoding='utf-8'))
            misses = saved.pop('_misses', []) if isinstance(saved, dict) else []
            result = {k: v for k, v in saved.items() if not k.startswith('_')}
        except Exception:
            result = {}
    if args.retry_misses:
        misses = []
    miss_set = set(misses)
    print('已有映射：%d 条，已跳过未匹配：%d 条' % (len(result), len(miss_set)), flush=True)

    for i, v in enumerate(targets, 1):
        vid = v['id']
        if vid in result or vid in miss_set:
            continue
        try:
            m = match_one(v, args.delay)
            if m:
                result[vid] = m
                print('[%3d/%d] %-12s → %s cid=%s dur=%ds score=%.2f | %s' % (
                    i, len(targets), vid, m['bvid'], m['cid'], m['duration'],
                    m['score'], m['title'][:52]), flush=True)
            else:
                misses.append(vid)
                print('[%3d/%d] %-12s — 未匹配 | %s' % (i, len(targets), vid, v.get('title', '')[:52]), flush=True)
        except Exception as e:
            misses.append(vid)
            print('[%3d/%d] %-12s ! %s' % (i, len(targets), vid, str(e)[:90]), flush=True)
        out = dict(result)
        if misses:
            out['_misses'] = misses
        with open(OUT, 'w', encoding='utf-8') as f:
            json.dump(out, f, ensure_ascii=False, indent=1)
        time.sleep(args.delay)
    print('完成：%d / %d 门匹配到 B 站音频源 → %s' % (len(result), len(targets), OUT), flush=True)


if __name__ == '__main__':
    main()
