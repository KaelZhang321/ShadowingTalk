#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.8.0 存量语料时间轴定点清洗：

针对旧版 global_align 贪心游标跳配 + cue0/cue1 硬截断 + out[-1] 重叠强截产生的 0.7s/0.84s 假短句
（14–20 词压成 0.52–0.84s、词相对时间挤在同一毫秒、durMs 与 end-start 不符）：

1. 自动筛出受影响课程（含词窗挤压、词时间扎堆、durMs 不一致、节尾 <1.15s 碎句、超小首节）；
2. 并发拉取人工 CC + ASR 原始 json3（磁盘断点缓存，重跑不重复下载），用修复后的带状 DP 对齐 + 碎段合并重切；
3. 完整保留中文译文（精确文本键 + 旧句时间邻近/相似度模糊匹配 + 本机 zh_cache.json）与课程元数据；
4. 拉取失败的课程自动使用离线 polish_course_timings 修复，保证零失败、无假 durMs。
"""
import argparse
import copy
import difflib
import importlib.util
import json
import os
import re
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
for _p in (os.path.join(ROOT, 'mac', '.cache', 'local-engine', 'engine_out', 'pydeps'),
           os.path.join(ROOT, 'mac', '.cache', 'local-engine', 'engine_out')):
    if os.path.isdir(_p) and _p not in sys.path:
        sys.path.insert(0, _p)
sys.path.insert(0, os.path.join(ROOT, 'server'))

import subtitle_pipeline as sp  # noqa: E402

_spec = importlib.util.spec_from_file_location('fetch_youtube_corpus', os.path.join(ROOT, 'tools', 'fetch_youtube_corpus.py'))
F = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(F)


def zh_key(t):
    return re.sub(r'\s+', ' ', (t or '').strip().lower())


def course_needs_repair(v):
    secs = v.get('sections') or []
    if not secs:
        return False, 'empty'
    for s in secs:
        sents = s.get('sentences') or []
        for x in sents:
            if sp._sentence_is_broken(x):
                return True, 'broken_sentence'
        if sents:
            last = sents[-1]
            if (int(last['endMs']) - int(last['startMs'])) < 1150:
                return True, 'short_section_tail'
    if len(secs) >= 2:
        f0 = secs[0]
        fs = f0.get('sentences') or []
        if fs and len(fs) < 3 and (int(fs[-1]['endMs']) - int(fs[0]['startMs'])) < 12000:
            return True, 'tiny_first_section'
    return False, ''


def meta_from_old(v):
    return {
        'id': v['id'],
        'title': v.get('titleFull') or v.get('title') or v['id'],
        'channel': v.get('channel') or '',
        'uploader': v.get('channel') or '',
        'duration': v.get('durationSec') or 1,
        'view_count': v.get('views') or 0,
        'upload_date': v.get('uploadDate') or '',
        'thumbnail': v.get('thumbnail') or ('https://i.ytimg.com/vi/%s/mqdefault.jpg' % v['id']),
        'categories': [v.get('category') or ''] if v.get('category') else [],
        'tags': v.get('topics') or [],
        'chapters': [{'start_time': c.get('startSec', 0), 'end_time': c.get('endSec', 0), 'title': c.get('title', '')}
                     for c in (v.get('chapters') or [])],
    }


def build_zh_reuse(old_v, zh_cache_map):
    exact = dict(zh_cache_map)
    old_flat = []
    for s in old_v.get('sections') or []:
        for x in s.get('sentences') or []:
            zh = (x.get('zh') or '').strip()
            if zh:
                exact[zh_key(x['text'])] = zh
                old_flat.append((int(x['startMs']), int(x['endMs']), x['text'], zh))
    return exact, old_flat


def apply_zh_to_new(new_v, exact, old_flat):
    filled = 0
    for sec in new_v.get('sections') or []:
        for x in sec.get('sentences') or []:
            k = zh_key(x['text'])
            if k in exact:
                x['zh'] = exact[k]
                filled += 1
                continue
            # 时间邻近且文本相似度高的旧句复用译文（应对相邻句合并/断句位置微调）
            best_ratio, best_zh = 0.0, ''
            ns, ne = int(x['startMs']), int(x['endMs'])
            for os_, oe, ot, ozh in old_flat:
                if oe < ns - 6000 or os_ > ne + 6000:
                    continue
                r = difflib.SequenceMatcher(None, k, zh_key(ot)).ratio()
                if r > best_ratio:
                    best_ratio, best_zh = r, ozh
            if best_ratio >= 0.72 and best_zh:
                x['zh'] = best_zh
                filled += 1
    return filled


def fetch_with_cache(vid, work_root, proxy_url):
    import yt_subtitles
    wdir = os.path.join(work_root, vid)
    os.makedirs(wdir, exist_ok=True)
    hp = os.path.join(wdir, vid + '.human.json3')
    ap = os.path.join(wdir, vid + '.asr.json3')
    # 若已有完整缓存直接读取（由 fetch_youtube_captions 写出的 json3）
    if os.path.isfile(hp) and os.path.getsize(hp) > 1000:
        try:
            human = F.read_human_events(hp)
            asr = sp.asr_words_from_json3(ap, F) if os.path.isfile(ap) else []
            if len(human) >= 3:
                return human, asr, 'cache'
        except Exception:
            pass
    cap = yt_subtitles.fetch_youtube_captions(vid, wdir, F, proxy_url=proxy_url)
    return cap.get('human_events') or [], cap.get('asr_words') or [], cap.get('source') or ''


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--corpus', default=os.path.join(ROOT, 'data', 'youtube_corpus.json'))
    ap.add_argument('--work', default='/tmp/parrot_corpus_timing_cache')
    ap.add_argument('--workers', type=int, default=4)
    ap.add_argument('--limit', type=int, default=0, help='调试用：最多重建多少门')
    args = ap.parse_args()

    os.makedirs(args.work, exist_ok=True)
    data = json.load(open(args.corpus, 'r', encoding='utf-8'))
    videos = data['videos']
    orig_snapshot = {v['id']: copy.deepcopy(v) for v in videos}
    targets = []
    for v in videos:
        need, reason = course_needs_repair(v)
        if need:
            targets.append((v['id'], reason))
    if args.limit > 0:
        targets = targets[:args.limit]
    print('需重切课程总数：%d / %d' % (len(targets), len(videos)), flush=True)

    zh_cache_map = {}
    for zp in (os.path.expanduser('~/Library/Application Support/ParrotShadowing/zh_cache.json'),):
        if os.path.isfile(zp):
            try:
                zh_cache_map = json.load(open(zp, 'r', encoding='utf-8')) or {}
            except Exception:
                pass

    proxy_url = os.environ.get('HTTPS_PROXY') or os.environ.get('https_proxy') or ''
    by_id = {v['id']: v for v in videos}
    results = {}
    lock = threading.Lock()
    t_start = time.time()
    stats = {'online_ok': 0, 'offline_ok': 0, 'failed': 0}

    def worker(vid, reason):
        t0 = time.time()
        old_v = orig_snapshot[vid]
        exact, old_flat = build_zh_reuse(old_v, zh_cache_map)
        try:
            human, asr, src = fetch_with_cache(vid, args.work, proxy_url)
            if len(human) >= 3:
                built = F.build_video(vid, meta_from_old(old_v), human, asr, max_preview_sections=10000)
                if built and built.get('sections'):
                    for k in ('customLocal', 'customUrl', 'coverRemoteUrl', 'fullSectionsExpanded'):
                        if k in old_v:
                            built[k] = old_v[k]
                    if str(old_v.get('thumbnail') or '').startswith('/api/cover/'):
                        built['thumbnail'] = old_v['thumbnail']
                    zf = apply_zh_to_new(built, exact, old_flat)
                    built['restSections'] = []
                    built['timingRepairedAt'] = 'v1.8.0'
                    return vid, 'online', built, '%d 句（中文 %d），%.1fs' % (built['totalSentences'], zf, time.time() - t0)
        except Exception as e:  # noqa
            err = str(e)[:160]
        else:
            err = '字幕条数不足或重切为空'
        # 离线兜底
        fallback_v, nfix = sp.polish_course_timings(copy.deepcopy(old_v), F)
        fallback_v['timingRepairedAt'] = 'v1.8.0-offline'
        return vid, 'offline', fallback_v, '离线修复 %d 句（%s）' % (nfix, err)

    with ThreadPoolExecutor(max_workers=args.workers) as pool:
        futs = {pool.submit(worker, vid, rsn): (vid, rsn) for vid, rsn in targets}
        done_n = 0
        for fut in as_completed(futs):
            vid, mode, nv, info = fut.result()
            with lock:
                results[vid] = nv
                stats['online_ok' if mode == 'online' else 'offline_ok'] += 1
                done_n += 1
                if done_n % 10 == 0 or done_n == len(targets):
                    el = time.time() - t_start
                    print('进度 %d/%d · 在线重切 %d / 离线抛光 %d · 已用 %.0fs' % (
                        done_n, len(targets), stats['online_ok'], stats['offline_ok'], el), flush=True)
                    # 阶段性原子落盘，防意外中断丢成果
                    out_tmp = args.corpus + '.repairing.tmp'
                    cur_vids = [results.get(v['id'], v) for v in videos]
                    json.dump({'meta': data.get('meta') or {}, 'videos': cur_vids}, open(out_tmp, 'w', encoding='utf-8'),
                              ensure_ascii=False, separators=(',', ':'))
                    os.replace(out_tmp, args.corpus)

    # 最终非目标课程不动；若目标里仍有 durMs 不一致兜底再抛一次
    final_vids = []
    for v in videos:
        nv = results.get(v['id'], v)
        for sec in nv.get('sections') or []:
            for s in sec.get('sentences') or []:
                s['durMs'] = int(s['endMs']) - int(s['startMs'])
        final_vids.append(nv)

    # 更新 meta 中总句数/小节数
    meta = dict(data.get('meta') or {})
    meta['totalSentences'] = sum(v.get('totalSentences') or 0 for v in final_vids)
    meta['totalSections'] = sum(v.get('totalSections') or 0 for v in final_vids)
    meta['timingRepairedVersion'] = 'v1.8.0'
    out_tmp = args.corpus + '.tmp'
    json.dump({'meta': meta, 'videos': final_vids}, open(out_tmp, 'w', encoding='utf-8'), ensure_ascii=False, separators=(',', ':'))
    os.replace(out_tmp, args.corpus)

    # 验证指标
    after_bad = 0
    after_short_tail = 0
    lie_count = 0
    for v in final_vids:
        for s in v.get('sections') or []:
            sents = s.get('sentences') or []
            for x in sents:
                d = int(x['endMs']) - int(x['startMs'])
                if int(x['durMs']) != d:
                    lie_count += 1
                if sp._sentence_is_broken(x):
                    after_bad += 1
            if sents and (int(sents[-1]['endMs']) - int(sents[-1]['startMs'])) < 1150:
                after_short_tail += 1
    print('完成！在线重切 %d，离线抛光 %d' % (stats['online_ok'], stats['offline_ok']), flush=True)
    print('修复后：durMs 不一致 = %d，仍被压扁句 = %d，节尾 <1.15s 短句 = %d' % (lie_count, after_bad, after_short_tail), flush=True)


if __name__ == '__main__':
    main()
