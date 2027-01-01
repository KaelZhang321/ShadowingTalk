#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""ShadowingTalk 极简按需 YouTube 桥接 CLI（仅负责 YouTube 相关能力，用完即退出，不常驻服务）。

子命令：
  probe <url>                          获取 YouTube 视频标题/频道/时长/封面元数据
  subtitles <videoId>                  拉取 YouTube 人工 CC 与 ASR 词级字幕（复用 yt_subtitles.py）
  download-audio <url_or_id> <dest>    用 yt-dlp 下载 m4a/mp4 音频到本地文件
  download-video <url_or_id> <dest>    用 yt-dlp 下载 H.264 (avc1, <=480p) MP4 原视频到本地文件
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile


def _emit(obj, code=0):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + '\n')
    sys.stdout.flush()
    sys.exit(code)


def _yt_url(url_or_id):
    s = str(url_or_id or '').strip()
    if s.startswith('http://') or s.startswith('https://'):
        return s
    return 'https://www.youtube.com/watch?v=' + s


def _yt_dlp_bin():
    here = os.path.dirname(os.path.abspath(__file__))
    cand = os.path.join(here, 'bin', 'yt-dlp')
    if os.path.isfile(cand):
        return cand
    return shutil.which('yt-dlp') or 'yt-dlp'


def _yt_base_cmd():
    return [_yt_dlp_bin(), '--no-warnings', '--no-playlist', '--js-runtimes', 'deno']


def cmd_probe(url):
    cmd = _yt_base_cmd() + ['--dump-single-json', '--skip-download', _yt_url(url)]
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
    if r.returncode != 0:
        err = r.stderr.decode('utf-8', 'replace').strip().splitlines()
        _emit({'ok': False, 'error': ' | '.join(err[-2:])[:280] or f'rc={r.returncode}'}, 1)
    try:
        info = json.loads(r.stdout.decode('utf-8', 'replace'))
    except Exception as e:
        _emit({'ok': False, 'error': str(e)[:200]}, 1)
    vid = str(info.get('id') or '').strip()
    thumb = str(info.get('thumbnail') or '').strip()
    if not thumb and vid:
        thumb = f'https://i.ytimg.com/vi/{vid}/hqdefault.jpg'
    _emit({
        'ok': True,
        'videoId': vid,
        'title': str(info.get('title') or vid).strip()[:120],
        'channel': str(info.get('channel') or info.get('uploader') or 'YouTube').strip()[:80],
        'durationSec': int(info.get('duration') or 0),
        'thumbnail': thumb,
    })


def cmd_subtitles(vid):
    here = os.path.dirname(os.path.abspath(__file__))
    if here not in sys.path:
        sys.path.insert(0, here)
    import yt_subtitles
    res = yt_subtitles.fetch_youtube_subtitles(vid)
    if not res:
        _emit({'ok': False, 'error': 'no_subtitles'}, 0)
    _emit({
        'ok': True,
        'source': res.get('source') or 'youtube',
        'human_events': res.get('human_events') or [],
        'asr_words': res.get('asr_words') or [],
    })


def _download_with_selectors(url_or_id, dest_path, selectors, timeout=360):
    dest_path = os.path.abspath(dest_path)
    os.makedirs(os.path.dirname(dest_path), exist_ok=True)
    work = tempfile.mkdtemp(prefix='st_yt_dl_')
    try:
        last_err = ''
        for sel in selectors:
            out_tpl = os.path.join(work, 'dl.%(ext)s')
            cmd = _yt_base_cmd() + ['-f', sel, '--force-overwrites', '-o', out_tpl, _yt_url(url_or_id)]
            r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
            if r.returncode == 0:
                files = [os.path.join(work, f) for f in os.listdir(work)
                         if os.path.isfile(os.path.join(work, f)) and os.path.getsize(os.path.join(work, f)) > 16384]
                if files:
                    src = max(files, key=lambda p: os.path.getsize(p))
                    tmp_dst = dest_path + '.tmp'
                    shutil.copyfile(src, tmp_dst)
                    os.replace(tmp_dst, dest_path)
                    _emit({'ok': True, 'path': dest_path, 'size': os.path.getsize(dest_path)})
            lines = [ln.strip() for ln in r.stderr.decode('utf-8', 'replace').splitlines() if ln.strip()]
            last_err = ' | '.join(lines[-2:])[:260] or f'rc={r.returncode}'
        _emit({'ok': False, 'error': last_err or 'yt-dlp download failed'}, 1)
    finally:
        shutil.rmtree(work, ignore_errors=True)


def cmd_download_audio(url_or_id, dest_path):
    _download_with_selectors(url_or_id, dest_path, [
        'bestaudio[ext=m4a]/bestaudio[ext=mp4]',
        'bestaudio',
    ], timeout=360)


def cmd_download_video(url_or_id, dest_path):
    _download_with_selectors(url_or_id, dest_path, [
        'best[ext=mp4][vcodec^=avc][height<=480][vcodec!=none]/best[ext=mp4][vcodec^=avc]/bv*[ext=mp4][vcodec^=avc][height<=480]/bv*[ext=mp4][vcodec^=avc]',
    ], timeout=420)


def main():
    if len(sys.argv) < 3:
        _emit({'ok': False, 'error': 'usage: yt_bridge.py <probe|subtitles|download-audio|download-video> <arg> [dest]'}, 2)
    action = sys.argv[1]
    if action == 'probe':
        cmd_probe(sys.argv[2])
    elif action == 'subtitles':
        cmd_subtitles(sys.argv[2])
    elif action == 'download-audio' and len(sys.argv) >= 4:
        cmd_download_audio(sys.argv[2], sys.argv[3])
    elif action == 'download-video' and len(sys.argv) >= 4:
        cmd_download_video(sys.argv[2], sys.argv[3])
    else:
        _emit({'ok': False, 'error': 'unknown command: ' + action}, 2)


if __name__ == '__main__':
    main()
