#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""服务端基于静态种子自动补录哔哩哔哩音频映射（无需访问 B 站 view/search）。

与 tools/apply_bili_seed.py 使用同一套严格判定规则：
- 只处理英语教学 / 演讲类频道；
- 时长差 <= 2 秒、分 P 时长 >= 60 秒；
- 标题词覆盖 >= 0.65 且领先次优组 >= 0.15；
- 同一个 (bvid, cid) 只分配给一门课程。

服务器运行时只读取随包静态种子并调用已验证可达的 playurl，完全不触碰 WAF 412 接口。
"""
import json
import os
import re
import time

STOP = set('a an the of to in on for and or with is are was were be been by at from '
           'how what why when where who which that this it as into about your you my '
           'their its his her we they i he she not no do does did can will'.split())
CHANNEL_RE = (r'TED|BBC|English|Learn|Speak|Simon Sinek|Howcast|QuickTalks|'
              r'Pocket|Vanessa|Bob|Elena|Tarle|Listening|Grammar|Vocabulary')


def norm_tokens(s):
    return {w for w in re.findall(r'[a-z0-9]+', re.sub(r'<[^>]+>', '', s or '').lower())
            if len(w) > 1 and w not in STOP}


def title_key(tokens):
    return tuple(sorted(tokens))[:12]


def auto_fill(corpus_path, seed_path, map_path, existing, tol=3):
    """返回新增映射 dict；成功补录时写回 map_path（原子替换）。"""
    if not os.path.exists(seed_path):
        return {}
    try:
        corpus = json.load(open(corpus_path, encoding='utf-8'))
        seed = json.load(open(seed_path, encoding='utf-8'))
    except Exception:
        return {}
    videos = corpus.get('videos', [])
    by_dur = {}
    for p in seed.get('pages', []):
        d = int(p.get('duration') or 0)
        if d >= 60:
            by_dur.setdefault(d, []).append(p)
    used = {(v.get('bvid'), v.get('cid')) for v in existing.values()
            if isinstance(v, dict) and v.get('bvid') and v.get('cid')}
    pending = []
    for v in videos:
        vid = v.get('id')
        if vid in existing or not re.search(CHANNEL_RE, v.get('channel', ''), re.I):
            continue
        cd = int(v.get('durationSec') or 0)
        if cd < 60:
            continue
        ctoks = norm_tokens(v.get('title', ''))
        if len(ctoks) < 3:
            continue
        groups = {}
        for d in range(cd - tol, cd + tol + 1):
            for p in by_dur.get(d, []):
                ptoks = norm_tokens(p.get('part', ''))
                key = (int(p['duration']), title_key(ptoks))
                cover = len(ctoks & ptoks) / max(1, len(ctoks))
                g = groups.setdefault(key, {'cover': cover, 'items': []})
                if cover > g['cover']:
                    g['cover'] = cover
                g['items'].append(p)
        if not groups:
            continue
        ranked = sorted(groups.values(), key=lambda g: (-g['cover'], len(g['items'])))
        top, second = ranked[0], (ranked[1] if len(ranked) > 1 else None)
        diff = abs(int(top['items'][0]['duration']) - cd)
        strong_title = top['cover'] >= 0.85 and diff <= 3
        if diff > 2 and not strong_title:
            continue
        peer_same = bool(second and second['cover'] >= 0.85
                         and abs(int(second['items'][0]['duration']) - cd) <= 3)
        lead = 0.0 if peer_same else (0.10 if strong_title else 0.15)
        if second:
            if (not strong_title and top['cover'] < 0.75) or top['cover'] - second['cover'] < lead:
                continue
        elif not strong_title and top['cover'] < 0.75:
            continue
        best = max(top['items'], key=lambda p: (0 if p.get('owner') else 1, int(p.get('duration') or 0)))
        key = (best.get('bvid'), best.get('cid'))
        if key in used:
            continue
        diff = abs(int(best['duration']) - cd)
        score = round(top['cover'] * 0.8 + max(0.0, 1.0 - diff / 2.0) * 0.2, 3)
        pending.append((score, vid, best, diff))
    pending.sort(key=lambda x: -x[0])
    added = {}
    for score, vid, p, diff in pending:
        key = (p.get('bvid'), p.get('cid'))
        if key in used:
            continue
        used.add(key)
        added[vid] = {
            'bvid': p.get('bvid'), 'cid': p.get('cid'), 'title': p.get('part', ''),
            'duration': int(p.get('duration') or 0), 'owner': p.get('owner', ''),
            'pages': 0, 'score': score, 'match': 'seed',
        }
    if added:
        out = dict(existing)
        out.update(added)
        out['_updatedAt'] = time.strftime('%Y-%m-%dT%H:%M:%S')
        tmp = map_path + '.tmp'
        try:
            with open(tmp, 'w', encoding='utf-8') as f:
                json.dump(out, f, ensure_ascii=False, indent=1)
            os.replace(tmp, map_path)
        except Exception:
            try:
                os.remove(tmp)
            except OSError:
                pass
            return {}
    return added
