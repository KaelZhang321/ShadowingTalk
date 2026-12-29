#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把历史预置语料中「只放前 3 节正文、其余塞进 restSections」的长课补全为全文带字幕小节。

背景：
fetch_youtube_corpus.build_video 早期默认 max_preview_sections=3（电视端预览截断），
导致 31 门超过约 3 分钟的课程只把前 3 节放进 sections.sentences，第 4 节起仅剩
{startMs, endMs, sentenceCount} 元数据被剥掉正文放进 restSections，Mac 端因此误显示为
「无逐句字幕区间」。实际上原课程 100% 的区间都有官方人工 CC 与词级时间轴。

本脚本只针对这类含 restSections 的课程，重新拉取官方人工 CC + ASR 词级时间戳，用同一套
F.build_video 切句算法生成全文句子，再按原有各小节边界（首段 startMs 列表）无缝归位，
保留原有小节编号、n、起止标签与进度存档，并回填已有中文缓存。
"""
import argparse
import importlib.util
import json
import os
import re
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, 'server'))


def load_fetch_module():
    spec = importlib.util.spec_from_file_location(
        'fetch_youtube_corpus', os.path.join(ROOT, 'tools', 'fetch_youtube_corpus.py'))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def zh_key(text):
    return re.sub(r'\s+', ' ', (text or '').strip().lower())


def expand_one(F, yt_subtitles, old_v, work_root, proxy_url=''):
    vid = old_v['id']
    human, asr = [], []
    last_err = ''
    for attempt in range(3):
        try:
            cap = yt_subtitles.fetch_youtube_captions(vid, os.path.join(work_root, vid), F, proxy_url=proxy_url)
            human = cap.get('human_events') or []
            asr = cap.get('asr_words') or []
            if len(human) >= 3:
                break
        except Exception as e:  # noqa
            last_err = str(e)
        time.sleep(1.2 * (attempt + 1))
    if len(human) < 3:
        raise RuntimeError('人工字幕条数不足: %d %s' % (len(human), last_err))
    meta = {
        'title': old_v.get('titleFull') or old_v.get('title') or vid,
        'channel': old_v.get('channel') or '',
        'uploader': old_v.get('channel') or '',
        'duration': old_v.get('durationSec') or 0,
        'chapters': [{'start_time': c.get('startSec', 0), 'title': c.get('title', '')}
                     for c in (old_v.get('chapters') or [])],
        'tags': [],
    }
    built = F.build_video(vid, meta, human, asr, max_preview_sections=10000)
    if not built or not built.get('sections'):
        raise RuntimeError('build_video 返回空')

    old_zh = {}
    for sec in (old_v.get('sections') or []):
        for s in (sec.get('sentences') or []):
            if (s.get('zh') or '').strip():
                old_zh[zh_key(s['text'])] = s['zh']

    new_sections = []
    prev_diff = None
    for idx, sec in enumerate(built['sections']):
        sents = sec.get('sentences') or []
        if not sents:
            continue
        base_hard = (sec.get('wpm') or 0) >= 160
        diff = ('难' if base_hard else '易') if idx == 0 else ('易' if prev_diff == '难' else '难')
        prev_diff = diff
        sent_out = []
        for x in sents:
            sent_out.append({
                'text': x['text'], 'startMs': int(x['startMs']), 'endMs': int(x['endMs']),
                'durMs': max(300, int(x['endMs']) - int(x['startMs'])),
                'words': x.get('words') or [], 'changes': x.get('changes') or [],
                'chunks': x.get('chunks') or [], 'zh': x.get('zh') or old_zh.get(zh_key(x['text']), ''),
            })
        new_sections.append({
            'id': '%s-%02d' % (vid, len(new_sections) + 1), 'n': len(new_sections) + 1,
            'startMs': int(sec['startMs']), 'endMs': int(sec['endMs']),
            'startLabel': F.fmt_mmss(int(sec['startMs'])), 'endLabel': F.fmt_mmss(int(sec['endMs'])),
            'durationSec': round((int(sec['endMs']) - int(sec['startMs'])) / 1000.0, 1),
            'sentenceCount': len(sent_out), 'wpm': sec.get('wpm') or 0,
            'level': sec.get('level') or '', 'levelBasis': sec.get('levelBasis') or '',
            'difficulty': diff, 'hardBase': '难' if base_hard else '易',
            'changes': sorted({c['type'] for x in sent_out for c in x['changes']}),
            'sentences': sent_out,
        })
    if len(new_sections) < 4:
        raise RuntimeError('自然小节数过少: %d' % len(new_sections))

    v = dict(old_v)
    v['sections'] = new_sections
    v['restSections'] = []
    v['totalSections'] = len(new_sections)
    v['totalSentences'] = sum(s['sentenceCount'] for s in new_sections)
    v['captionVersion'] = 2
    v['fullSectionsExpanded'] = True
    return v, len(human), len(asr)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--corpus', default=os.path.join(ROOT, 'data', 'youtube_corpus.json'))
    ap.add_argument('--input', default='', help='从指定原始语料读取（默认同 --corpus）')
    ap.add_argument('--work', default='/tmp/parrot_expand_full_sections')
    ap.add_argument('--zh-cache', default='', help='可选：本机 zh_cache.json 用于预填中文')
    ap.add_argument('--out', default='', help='默认原地写回 --corpus（先备份）')
    args = ap.parse_args()

    for p in (os.path.join(ROOT, 'mac', '.cache', 'local-engine', 'engine_out', 'pydeps'),
              os.path.join(ROOT, 'mac', '.cache', 'local-engine', 'engine_out'),
              os.path.join(ROOT, 'server')):
        if p not in sys.path:
            sys.path.insert(0, p)
    import yt_subtitles

    F = load_fetch_module()
    src = args.input or args.corpus
    data = json.load(open(src, 'r', encoding='utf-8'))
    videos = data.get('videos') or []
    targets = [v for v in videos if v.get('restSections') and len(v.get('sections') or []) < int(v.get('totalSections') or 0)]
    print('待补全长课：%d 门' % len(targets))

    zh_cache_map = {}
    if args.zh_cache and os.path.isfile(args.zh_cache):
        raw_z = json.load(open(args.zh_cache, 'r', encoding='utf-8'))
        zh_cache_map.update(raw_z)
        print('载入中文缓存词条：%d' % len(zh_cache_map))

    proxy_url = os.environ.get('HTTPS_PROXY') or os.environ.get('https_proxy') or ''
    os.makedirs(args.work, exist_ok=True)
    ok, fail = 0, []
    t0 = time.time()
    for idx, old_v in enumerate(targets, 1):
        vid = old_v['id']
        try:
            new_v, nh, na = expand_one(F, yt_subtitles, old_v, args.work, proxy_url)
            # 应用中文缓存回填
            filled = 0
            for sec in new_v['sections']:
                for s in sec['sentences']:
                    if not s.get('zh') and zh_cache_map.get(zh_key(s['text'])):
                        s['zh'] = zh_cache_map[zh_key(s['text'])]
                        filled += 1
            for i, v in enumerate(videos):
                if v['id'] == vid:
                    videos[i] = new_v
                    break
            ok += 1
            zh_total = sum(1 for sec in new_v['sections'] for s in sec['sentences'] if s.get('zh'))
            print('[%d/%d] OK %s 节 %d→%d rest %d→0 句 %d（每节 %s）中文已备 %d' % (
                idx, len(targets), vid, len(old_v.get('sections') or []), new_v['totalSections'],
                len(old_v.get('restSections') or []), new_v['totalSentences'],
                ','.join(str(s['sentenceCount']) for s in new_v['sections'][:6]) + '…', zh_total), flush=True)
        except Exception as e:  # noqa
            fail.append((vid, str(e)))
            print('[%d/%d] FAIL %s %s' % (idx, len(targets), vid, e), flush=True)

    data['videos'] = videos
    out = args.out or args.corpus
    bak = '/tmp/youtube_corpus_preview3_backup.json'
    if out == args.corpus and src == args.corpus and not os.path.exists(bak):
        import shutil
        shutil.copy2(args.corpus, bak)
        print('已备份原语料到', bak)
    with open(out, 'w', encoding='utf-8') as f:
        json.dump(data, f, ensure_ascii=False, separators=(',', ':'))
    print('完成：成功 %d，失败 %d，用时 %.1fs，输出 %s（%d 字节）' % (ok, len(fail), time.time() - t0, out, os.path.getsize(out)))
    if fail:
        print('失败明细：', fail)
        sys.exit(1)


if __name__ == '__main__':
    main()
