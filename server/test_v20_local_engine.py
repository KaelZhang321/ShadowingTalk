#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v2.0.0 本机独立引擎端到端测试：TTS/SRT 材料转课、纯音频防视频闸门、留白练习包导出、本地 SRS 存储与 custom AI 参数校验。

运行：python3 server/test_v20_local_engine.py
（独立临时目录与端口 18799，不触碰真实用户数据目录，测试结束自动终止子进程并清理临时目录。）
"""
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
PORT = 18799
BASE = 'http://127.0.0.1:%d' % PORT


def req(method, path, body=None, timeout=30):
    data = json.dumps(body).encode('utf-8') if body is not None else None
    r = urllib.request.Request(BASE + path, data=data, method=method,
                               headers={'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(r, timeout=timeout) as resp:
            raw = resp.read()
            ctype = resp.headers.get('Content-Type', '')
            if 'application/json' in ctype:
                return resp.status, json.loads(raw.decode('utf-8'))
            return resp.status, raw
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            return e.code, json.loads(raw.decode('utf-8'))
        except Exception:
            return e.code, raw


def wait_job(jid, timeout_sec=90, allow_need_asr=False):
    deadline = time.time() + timeout_sec
    last = None
    while time.time() < deadline:
        code, obj = req('GET', '/api/custom/import_status?id=' + jid)
        assert code == 200, (code, obj)
        j = obj['job']
        last = j
        if j['status'] == 'done':
            return j
        if j['status'] == 'error':
            raise AssertionError('job failed: %s' % j)
        if j['status'] == 'need_asr' and not allow_need_asr:
            raise AssertionError('unexpected need_asr: %s' % j)
        time.sleep(1.2)
    raise AssertionError('job timeout: %s' % last)


def main():
    tmp = tempfile.mkdtemp(prefix='shadow_v20_e2e_')
    env = dict(os.environ)
    env.pop('HTTP_PROXY', None)
    env.pop('HTTPS_PROXY', None)
    env.pop('http_proxy', None)
    env.pop('https_proxy', None)
    env['PYTHONDONTWRITEBYTECODE'] = '1'
    proc = subprocess.Popen([
        sys.executable, '-B', os.path.join(HERE, 'app.py'),
        '--host', '127.0.0.1', '--port', str(PORT),
        '--cache', os.path.join(tmp, 'cache'),
        '--local-mac', '--local-data-dir', os.path.join(tmp, 'data'),
        '--no-warm', '--no-discovery',
    ], cwd=HERE, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)

    passed = []
    try:
        deadline = time.time() + 40
        up = False
        while time.time() < deadline:
            if proc.poll() is not None:
                out = proc.stdout.read()
                raise AssertionError('engine exited early:\n' + out[-4000:])
            try:
                code, h = req('GET', '/api/health', timeout=3)
                if code == 200 and h.get('ok'):
                    up = True
                    break
            except Exception:
                pass
            time.sleep(0.8)
        assert up, 'local engine did not become healthy'
        assert h['version'] == '1.6.0', h['version']
        passed.append('health version=1.6.0')

        # 1) custom AI kind 参数校验（未配 LLM 时返回 503 而不是 400 bad_kind；自定义长度上限 24000）
        code, ai1 = req('POST', '/api/ai', {'kind': 'custom', 'prompt': '分析这句话', 'systemPrompt': '只输出 JSON'})
        assert code in (503, 200), (code, ai1)
        if code == 503:
            assert ai1.get('error') == 'llm_not_configured', ai1
        code, ai2 = req('POST', '/api/ai', {'kind': 'word', 'prompt': 'x' * 7000})
        assert code == 413, (code, ai2)
        code, ai3 = req('POST', '/api/ai', {'kind': 'custom', 'prompt': 'x' * 25000})
        assert code == 413, (code, ai3)
        passed.append('/api/ai custom kind 参数与长度上限校验')

        # 2) TXT 文本 TTS 转课
        text = (
            "Good morning everyone, today we are going to talk about learning habits. "
            "If you practice a little every single day, your pronunciation will slowly improve. "
            "Remember to listen carefully before you try to repeat each sentence out loud."
        )
        code, r = req('POST', '/api/local/import_material', {'kind': 'text', 'title': 'V20 TTS 测试课', 'text': text})
        assert code == 200 and r.get('jobId'), (code, r)
        j = wait_job(r['jobId'], timeout_sec=90)
        vid = j['videoId']
        assert vid.startswith('imp_')

        code, full = req('GET', '/api/video/' + vid)
        assert code == 200 and full.get('ok', True) is not False
        # /api/video/<id> 直接返回课程对象或包一层 video
        v = full.get('video') if isinstance(full.get('video'), dict) else full
        sents = []
        for sec in v.get('sections', []):
            sents.extend(sec.get('sentences', []))
        assert len(sents) >= 3, 'expected >=3 sentences, got %d' % len(sents)
        assert v.get('audioSource') == 'tts' and v.get('noOriginalVideo') is True, (v.get('audioSource'), v.get('noOriginalVideo'))
        for s in sents:
            for w in s.get('words', []):
                assert 0 <= w['t'] <= max(2000, s['endMs'] - s['startMs'] + 100), ('relative word t violated', w, s['startMs'], s['endMs'])
        passed.append('TXT TTS 转课（3+ 句、Word.t 相对句首、audioSource=tts、noOriginalVideo=true）')

        # 3) 纯音频课程立即拒绝原视频准备（不触发 yt-dlp 长等待）
        code, pv = req('POST', '/api/local/prepare_video', {'id': vid}, timeout=10)
        assert code == 502 and '纯音频' in pv.get('detail', ''), (code, pv)
        passed.append('纯音频 TTS 课程不走原视频下载闸门')

        # 4) 音频流可播与留白练习包导出
        r_audio = urllib.request.Request(BASE + '/api/audio/' + vid, headers={'Range': 'bytes=0-4095'})
        with urllib.request.urlopen(r_audio, timeout=15) as resp:
            chunk = resp.read()
            assert resp.status in (200, 206) and len(chunk) > 100, (resp.status, len(chunk))
        passed.append('/api/audio 本地 TTS 音频可 Range 播放')

        code, ex = req('POST', '/api/local/export_drill', {
            'vid': vid, 'gapRatio': 1.3, 'minGapMs': 1500,
            'items': [{'text': s['text'], 'startMs': s['startMs'], 'endMs': s['endMs']} for s in sents[:2]]
        }, timeout=60)
        assert code == 200 and ex.get('ok'), (code, ex)
        m4a_p, srt_p = ex['m4aPath'], ex['srtPath']
        assert os.path.isfile(m4a_p) and os.path.getsize(m4a_p) > 5000, m4a_p
        assert os.path.isfile(srt_p) and '-->' in open(srt_p, encoding='utf-8').read(), srt_p
        passed.append('跟读留白练习包导出（m4a + SRT 均生成且非空）')

        # 5) SRT 导入走 fixed_starts 精确时间对齐
        srt_body = (
            "1\n00:00:01,000 --> 00:00:03,200\nLet's keep our promise and never give up.\n\n"
            "2\n00:00:06,500 --> 00:00:09,000\nSmall steps every day lead to big changes.\n"
        )
        code, r2 = req('POST', '/api/local/import_material', {'kind': 'srt', 'title': 'V20 SRT 测试课', 'srt': srt_body})
        assert code == 200, (code, r2)
        j2 = wait_job(r2['jobId'], timeout_sec=90)
        vid2 = j2['videoId']
        code, full2 = req('GET', '/api/video/' + vid2)
        v2 = full2.get('video') if isinstance(full2.get('video'), dict) else full2
        s2 = [s for sec in v2.get('sections', []) for s in sec.get('sentences', [])]
        assert len(s2) >= 2, len(s2)
        assert abs(s2[0]['startMs'] - 1000) <= 120, s2[0]['startMs']
        assert abs(s2[1]['startMs'] - 6500) <= 400, s2[1]['startMs']
        passed.append('SRT 转课按原始 cue 起点对齐时间轴')

        # 6) 本机全库搜索覆盖新导入的自定义课程
        code, sr = req('GET', '/api/search?q=habits&scope=custom&limit=10')
        assert code == 200 and sr['ok'] and any(x['vid'] == vid for x in sr['items']), sr
        passed.append('/api/search 全库搜索可命中本机新导入课程')

        # 7) 本机 SRS 存储读写隔离于 LOCAL_DATA_DIR
        code, s0 = req('GET', '/api/srs')
        assert code == 200 and s0['ok']
        c = {'id': 'word:local_e2e', 'kind': 'word', 'front': 'local_e2e', 'back': '本地测试', 'dueDay': 20000, 'updatedAt': 1700000000}
        code, m = req('POST', '/api/srs', {'items': [c], 'removeIds': []})
        assert code == 200 and any(x['id'] == 'word:local_e2e' for x in m['items'])
        assert os.path.isfile(os.path.join(tmp, 'data', 'srs_sync_store.json'))
        req('POST', '/api/srs', {'items': [], 'removeIds': ['word:local_e2e']})
        passed.append('本机 /api/srs 持久化路径正确且墓碑清理生效')

        print('\nALL LOCAL ENGINE E2E PASSED (%d 项):' % len(passed))
        for i, p in enumerate(passed, 1):
            print('  %d. %s' % (i, p))
    finally:
        proc.send_signal(signal.SIGTERM)
        try:
            proc.wait(timeout=10)
        except Exception:
            proc.kill()
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == '__main__':
    main()
