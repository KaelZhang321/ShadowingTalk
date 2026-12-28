#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""采集哔哩哔哩英语学习合集的分 P 清单，生成随包静态种子 data/bili_catalog_seed.json。

设计前提：国内云服务器仅能访问 B 站 playurl + 音频 CDN，view/search 被 WAF 412 拦截。
因此把「候选发现」放在开发期一次性完成，把结果作为静态种子随包入库；
服务器运行时只用 playurl 解析音频，不再触碰 WAF 接口。

用法：
    python3 tools/build_bili_seed.py                 # 采集内置 BV 列表并合并已有种子
    python3 tools/build_bili_seed.py --search        # 额外按关键词搜索发现新合集（较慢）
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

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SEED = os.path.join(ROOT, 'data', 'bili_catalog_seed.json')

# 已确认的 TED / TED-Ed / BBC Learning English 高容量合集（约 20+ 条至 1000 集）
BV_LIST = [
    # TED 演讲合集
    'BV1Rr4y147Jv', 'BV1UbyZB9ERb', 'BV1DwrsBpEHR', 'BV1d31qzbEVL',
    'BV1WVTkzFEkd', 'BV1sb411h7de', 'BV1ybgv6iE1H', 'BV1RV2wB5EiR',
    'BV18s411874h', 'BV1s4411V7D8', 'BV1py411z75b', 'BV1wx411W7qj',
    # TED-Ed 动画合集
    'BV1TK421i72D', 'BV1zt4y1z72D', 'BV1Gf4y1y7wc', 'BV1fx4y1B7UV',
    'BV1fe3j6VESZ', 'BV1qeCjzKEZ2',
    # BBC Learning English / 6 Minute English / 随身英语合集
    'BV1J5Wj63Esq', 'BV1sbhdzfEqf', 'BV1pHzqB3EyW', 'BV1jYC6YREbg',
    'BV19VM16zEBV', 'BV1ngzSBTErF', 'BV1n74t6UE7F', 'BV1L8M26mEUr',
    'BV1bDoLYVE1k', 'BV1JntjerEsR', 'BV1xRkQz1E5a', 'BV11LkkznEEg',
    'BV1d5q1YDELo', 'BV1a6aJ6bEer', 'BV19Mgd66E1J', 'BV1qa4y1V7nk',
]

SEARCH_KWS = [
    'TED演讲 合集', 'TED-ED 双语', 'TED-ED 动画 英语',
    'BBC Learning English', 'BBC 六分钟英语', 'BBC英语 听力 合集',
    '英语 影子跟读 合集',
]


def discover(delay):
    found = []
    for kw in SEARCH_KWS:
        try:
            res = M.search(kw)
            for it in res:
                bv = it.get('bvid')
                dur = M.dur_sec(it.get('duration'))
                title = M.clean_title(it.get('title', ''))
                if bv and dur >= 600 and re.search(r'合集|全集|全\d+|系列|100|200|500|1000', title, re.I):
                    found.append(bv)
            print('搜索 %-26s → %d 条，累计候选 %d' % (kw, len(res), len(set(found))), flush=True)
        except Exception as e:
            print('搜索 %s 失败：%s' % (kw, str(e)[:80]), flush=True)
        time.sleep(delay)
    return sorted(set(found))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--search', action='store_true', help='通过搜索接口补充候选合集')
    ap.add_argument('--delay', type=float, default=1.0)
    ap.add_argument('--max-pages', type=int, default=1500, help='单个合集最多收录分 P 数')
    args = ap.parse_args()

    seed = {'updatedAt': '', 'sources': [], 'pages': []}
    if os.path.exists(SEED):
        try:
            seed = json.load(open(SEED, encoding='utf-8'))
        except Exception:
            pass
    pages = {(p['bvid'], p['cid']): p for p in seed.get('pages', [])}
    sources = {s['bvid']: s for s in seed.get('sources', [])}

    bvs = list(BV_LIST)
    if args.search:
        bvs = sorted(set(bvs + discover(args.delay)))
    todo = [b for b in bvs if b not in sources]
    print('合集总数 %d，待采集 %d，已有分 P %d' % (len(bvs), len(todo), len(pages)), flush=True)

    for i, bv in enumerate(todo, 1):
        try:
            info = M.view(bv)
            if not info:
                print('[%3d/%d] %s — view 不可用' % (i, len(todo), bv), flush=True)
                continue
            owner = (info.get('owner') or {}).get('name', '')
            title = M.clean_title(info.get('title', ''))
            ps = (info.get('pages') or [])[:args.max_pages]
            for p in ps:
                cid = int(p.get('cid') or 0)
                if not cid:
                    continue
                pages[(bv, cid)] = {
                    'bvid': bv,
                    'cid': cid,
                    'duration': int(p.get('duration') or 0),
                    'part': M.clean_title(p.get('part') or ''),
                    'owner': owner,
                    'p': int(p.get('page') or 0),
                }
            sources[bv] = {
                'bvid': bv, 'title': title, 'owner': owner,
                'pageCount': len(ps), 'collectedAt': datetime.date.today().isoformat(),
            }
            print('[%3d/%d] %-14s %4d 分P | %s' % (i, len(todo), bv, len(ps), title[:52]), flush=True)
        except Exception as e:
            print('[%3d/%d] %-14s ! %s' % (i, len(todo), bv, str(e)[:90]), flush=True)
        seed['updatedAt'] = datetime.datetime.now().isoformat(timespec='seconds')
        seed['sources'] = list(sources.values())
        seed['pages'] = list(pages.values())
        with open(SEED, 'w', encoding='utf-8') as f:
            json.dump(seed, f, ensure_ascii=False, separators=(',', ':'))
        time.sleep(args.delay)
    print('完成：%d 个合集，%d 个分 P → %s' % (len(sources), len(pages), SEED), flush=True)


if __name__ == '__main__':
    main()
