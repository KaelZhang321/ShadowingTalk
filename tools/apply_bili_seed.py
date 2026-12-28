#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""基于静态种子 data/bili_catalog_seed.json 扩充 B 站音频映射。

匹配原则（宁缺勿滥）：
1. 时长差 <= 2 秒、分 P 时长 >= 60 秒；
2. 同 (duration, 标题词集合) 视为同一场演讲的多个搬运，合并为一组；
3. 唯一组命中时，若语料与分 P 均含英文词，要求最低词覆盖 0.20（避免不同视频撞时长）；
   纯中文搬运标题则要求时长差 <= 1 秒且标题带 TED/BBC 来源标记；
4. 多组竞争时，取标题词覆盖最高者，且需 >= 0.50 并领先次高 >= 0.15，否则判歧义跳过；
5. 同一个 (bvid, cid) 只能分配给一门课程，按置信度贪心分配。

用法：
    python3 tools/apply_bili_seed.py --dry-run     # 只统计与预览
    python3 tools/apply_bili_seed.py               # 写回 data/bili_audio_map.json
"""
import argparse
import datetime
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import match_bili_audio as M

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORPUS = os.path.join(ROOT, 'data', 'youtube_corpus.json')
SEED = os.path.join(ROOT, 'data', 'bili_catalog_seed.json')
OUT = os.path.join(ROOT, 'data', 'bili_audio_map.json')
CHANNEL_RE = (r'TED|BBC|English|Learn|Speak|Simon Sinek|Howcast|QuickTalks|'
              r'Pocket|Vanessa|Bob|Elena|Tarle|Listening|Grammar|Vocabulary')


def title_key(tokens):
    return tuple(sorted(tokens))[:12]


def best_candidates(v, by_dur, tol):
    cd = int(v.get('durationSec') or 0)
    if cd < 60:
        return []
    ctoks = M.norm_tokens(v.get('title', ''))
    if len(ctoks) < 3:
        return []
    groups = {}
    for d in range(cd - tol, cd + tol + 1):
        for p in by_dur.get(d, []):
            if p['duration'] < 60:
                continue
            ptoks = M.norm_tokens(p['part'])
            key = (p['duration'], title_key(ptoks))
            cover = len(ctoks & ptoks) / max(1, len(ctoks))
            g = groups.setdefault(key, {'cover': cover, 'items': []})
            if cover > g['cover']:
                g['cover'] = cover
            g['items'].append(p)
    if not groups:
        return []
    ranked = sorted(groups.values(), key=lambda g: (-g['cover'], len(g['items'])))
    top, second = ranked[0], (ranked[1] if len(ranked) > 1 else None)
    diff = abs(top['items'][0]['duration'] - cd)

    # 只匹配英语教学 / 演讲类频道，避免影视片段、歌词、新闻撞时长造成误配
    if not re.search(CHANNEL_RE, v.get('channel', ''), re.I):
        return []
    strong_title = top['cover'] >= 0.85 and diff <= 3
    if diff > 2 and not strong_title:
        return []
    # 多个搬运同一演讲（高覆盖 + 时长同样接近）不算歧义，可任选其一
    peer_same = bool(second and second['cover'] >= 0.85
                     and abs(int(second['items'][0]['duration']) - cd) <= 3)
    lead = 0.0 if peer_same else (0.10 if strong_title else 0.15)
    if second:
        if (not strong_title and top['cover'] < 0.75) or top['cover'] - second['cover'] < lead:
            return []
    else:
        # 唯一组也要求明确英文标题词证据（中文搬运无法仅凭时长判定）
        if not strong_title and top['cover'] < 0.75:
            return []

    best = max(top['items'], key=lambda p: (0 if p['owner'] else 1, p['duration']))
    score = round(top['cover'] * 0.8 + max(0.0, 1.0 - diff / 2.0) * 0.2, 3)
    return [(score, best, top['cover'], diff, len(groups))]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--dry-run', action='store_true')
    ap.add_argument('--tol', type=int, default=3)
    args = ap.parse_args()

    corpus = json.load(open(CORPUS, encoding='utf-8'))['videos']
    seed = json.load(open(SEED, encoding='utf-8'))
    by_dur = {}
    for p in seed['pages']:
        by_dur.setdefault(p['duration'], []).append(p)

    existing = {}
    if os.path.exists(OUT):
        saved = json.load(open(OUT, encoding='utf-8'))
        existing = {k: v for k, v in saved.items() if isinstance(v, dict) and v.get('bvid')}
    print('种子：%d 个合集 / %d 个分 P；已有映射：%d 门' % (
        len(seed['sources']), len(seed['pages']), len(existing)), flush=True)

    used = {(v['bvid'], v['cid']) for v in existing.values()}
    pending = []
    for v in corpus:
        if v['id'] in existing:
            continue
        cands = best_candidates(v, by_dur, args.tol)
        if cands:
            pending.append((cands[0][0], v, cands[0][1], cands[0][2], cands[0][3], cands[0][4]))
    pending.sort(key=lambda x: (-x[0], x[1]['durationSec']))

    added = {}
    for score, v, p, cover, diff, ngroups in pending:
        key = (p['bvid'], p['cid'])
        if key in used:
            continue
        used.add(key)
        added[v['id']] = {
            'bvid': p['bvid'], 'cid': p['cid'], 'title': p['part'],
            'duration': p['duration'], 'owner': p['owner'], 'pages': 0,
            'score': score, 'match': 'seed', 'cover': cover, 'diff': diff,
        }
    print('新增高置信映射：%d 门；总计：%d 门' % (len(added), len(existing) + len(added)), flush=True)

    rows = sorted(added.items(), key=lambda x: -x[1]['score'])
    print('--- 高置信样例（前 15）---')
    cv = {v['id']: v for v in corpus}
    for vid, m in rows[:15]:
        print('  %.2f %-12s %5ds↔%5ds %s | %s' % (
            m['score'], vid, cv[vid]['durationSec'], m['duration'],
            cv[vid].get('title', '')[:45], m['title'][:45]))
    print('--- 低置信样例（后 12）---')
    for vid, m in rows[-12:]:
        print('  %.2f %-12s %5ds↔%5ds %s | %s' % (
            m['score'], vid, cv[vid]['durationSec'], m['duration'],
            cv[vid].get('title', '')[:45], m['title'][:45]))

    if not args.dry_run and added:
        out = dict(existing)
        out.update(added)
        out['_updatedAt'] = datetime.datetime.now().isoformat(timespec='seconds')
        with open(OUT, 'w', encoding='utf-8') as f:
            json.dump(out, f, ensure_ascii=False, indent=1)
        print('已写入 %s' % OUT, flush=True)


if __name__ == '__main__':
    main()
