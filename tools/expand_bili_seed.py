#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""按语料课程英文标题搜索哔哩哔哩单集/合集，把候选分 P 增量加入静态种子。

与 build_bili_seed.py 的分工：
- build_bili_seed.py 采集已知高容量合集的分 P 清单；
- 本脚本针对尚未匹配的课程，用「频道标签 + 标题关键词」搜索候选 BV，
  再展开分 P 补充到 data/bili_catalog_seed.json；
- 真正的匹配判定统一由 apply_bili_seed.py 按严格标题覆盖 + 时长差执行。

支持断点续跑：已处理课程记录在 seed['_searched'] 中。
"""
import argparse
import datetime
import json
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import match_bili_audio as M
import apply_bili_seed as A

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORPUS = os.path.join(ROOT, 'data', 'youtube_corpus.json')
SEED = os.path.join(ROOT, 'data', 'bili_catalog_seed.json')
OUT = os.path.join(ROOT, 'data', 'bili_audio_map.json')

NOISE = re.compile(r'MV|歌单|伴奏|翻唱|原声|ost|舞蹈|游戏|直播|带货|课程报名|广告|'
                   r'BLACKPINK|Taylor Swift| aespa|钢琴|吉他|有声书|动画电影', re.I)


def channel_tag(ch):
    c = (ch or '').lower()
    if 'ted-ed' in c:
        return 'TED-Ed'
    if 'ted' in c:
        return 'TED演讲'
    if 'bbc' in c:
        return 'BBC Learning English'
    return ''


def queries(v):
    title = M.clean_title(v.get('title', ''))
    sig = [w for w in re.findall(r'[a-z0-9]+', title.lower())
           if len(w) > 2 and w not in M.STOP and not w.isdigit()]
    tag = channel_tag(v.get('channel', ''))
    qs = []
    if tag and sig:
        qs.append(tag + ' ' + ' '.join(sig[:4]))
        qs.append(' '.join(sig[:3]) + ' ' + tag)
    elif sig:
        qs.append(' '.join(sig[:5]))
        qs.append(' '.join(sig[:3]) + ' English')
    return qs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--limit', type=int, default=300)
    ap.add_argument('--delay', type=float, default=0.75)
    ap.add_argument('--top', type=int, default=8)
    args = ap.parse_args()

    corpus = json.load(open(CORPUS, encoding='utf-8'))['videos']
    seed = json.load(open(SEED, encoding='utf-8'))
    existing = {}
    if os.path.exists(OUT):
        saved = json.load(open(OUT, encoding='utf-8'))
        existing = {k: v for k, v in saved.items() if isinstance(v, dict) and v.get('bvid')}
    pages = {(p['bvid'], p['cid']): p for p in seed['pages']}
    sources = {s['bvid']: s for s in seed['sources']}
    searched = set(seed.get('_searched', []))

    targets = [v for v in corpus
               if v['id'] not in existing and re.search(A.CHANNEL_RE, v.get('channel', ''), re.I)
               and v['id'] not in searched][:args.limit]
    print('待搜索课程：%d（已有映射 %d，种子分 P %d，已搜过 %d）' % (
        len(targets), len(existing), len(pages), len(searched)), flush=True)

    for i, v in enumerate(targets, 1):
        sig = set(w for w in re.findall(r'[a-z0-9]+', M.clean_title(v.get('title', '')).lower())
                  if len(w) > 2 and w not in M.STOP)
        cands = []
        try:
            for q in queries(v):
                res = M.search(q)
                for it in res[:args.top]:
                    bv = it.get('bvid')
                    bt = M.clean_title(it.get('title', ''))
                    if not bv or NOISE.search(bt):
                        continue
                    tokens = M.norm_tokens(bt)
                    if not (tokens & sig) and not re.search(r'TED|BBC', bt, re.I):
                        continue
                    if bv not in [c[0] for c in cands]:
                        cands.append((bv, bt))
                time.sleep(args.delay)
                if cands:
                    break
        except Exception as e:
            print('[%3d/%d] %-12s 搜索失败 %s' % (i, len(targets), v['id'], str(e)[:50]), flush=True)

        added = 0
        for bv, bt in cands[:3]:
            if bv in sources:
                continue
            try:
                info = M.view(bv)
                if not info:
                    continue
                owner = (info.get('owner') or {}).get('name', '')
                ps = (info.get('pages') or [])[:200]
                for p in ps:
                    cid = int(p.get('cid') or 0)
                    if not cid:
                        continue
                    pages[(bv, cid)] = {
                        'bvid': bv, 'cid': cid,
                        'duration': int(p.get('duration') or 0),
                        'part': M.clean_title(p.get('part') or ''),
                        'owner': owner, 'p': int(p.get('page') or 0),
                    }
                sources[bv] = {
                    'bvid': bv, 'title': M.clean_title(info.get('title', '')),
                    'owner': owner, 'pageCount': len(ps),
                    'collectedAt': datetime.date.today().isoformat(), 'via': 'search',
                }
                added += len(ps)
                time.sleep(args.delay)
            except Exception:
                time.sleep(args.delay)
        searched.add(v['id'])
        if i % 10 == 0 or added:
            print('[%3d/%d] %-12s 候选 %d → 新增分 P %d（累计 %d）| %s' % (
                i, len(targets), v['id'], len(cands), added, len(pages),
                M.clean_title(v.get('title', ''))[:42]), flush=True)
        seed['updatedAt'] = datetime.datetime.now().isoformat(timespec='seconds')
        seed['sources'] = list(sources.values())
        seed['pages'] = list(pages.values())
        seed['_searched'] = sorted(searched)
        with open(SEED, 'w', encoding='utf-8') as f:
            json.dump(seed, f, ensure_ascii=False, separators=(',', ':'))
        time.sleep(args.delay)
    print('完成：%d 个合集 / %d 个分 P / 已搜 %d 门' % (len(sources), len(pages), len(searched)), flush=True)


if __name__ == '__main__':
    main()
