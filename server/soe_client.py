#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""腾讯云口语评测（SOE-N，product/1774）客户端与私有配置读写。

安全约定：
- SecretId / SecretKey 只写入用户私有目录 soe_config.json（0600 权限），绝不写入日志、stdout 或返回给客户端完整明文；
- 对外只返回掩码状态（configured / appId 后四位 / secretId 掩码 / engineType）。
"""
import base64
import hashlib
import hmac
import json
import math
import os
import re
import struct
import subprocess
import tempfile
import time
import urllib.parse
import uuid

HOST = 'soe.cloud.tencent.com'
PATH_PREFIX = '/soe/api/'


def config_path(local_data_dir):
    return os.path.join(local_data_dir, 'soe_config.json')


def load_config(local_data_dir):
    p = config_path(local_data_dir)
    if not os.path.isfile(p):
        return {}
    try:
        with open(p, 'r', encoding='utf-8') as f:
            return json.load(f)
    except Exception:
        return {}


def save_config(local_data_dir, data):
    os.makedirs(local_data_dir, exist_ok=True)
    p = config_path(local_data_dir)
    tmp = p + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
    os.chmod(tmp, 0o600)
    os.replace(tmp, p)
    os.chmod(p, 0o600)


def public_config(local_data_dir):
    c = load_config(local_data_dir)
    sid = c.get('secretId') or ''
    appid = str(c.get('appId') or '')
    mask_sid = (sid[:4] + '*' * max(4, len(sid) - 8) + sid[-4:]) if len(sid) >= 10 else ('*' * len(sid) if sid else '')
    return {
        'configured': bool(c.get('appId') and sid and c.get('secretKey')),
        'enabled': bool(c.get('enabled', True)),
        'appIdTail': appid[-4:] if appid else '',
        'appId': appid if appid else '',
        'secretIdMask': mask_sid,
        'engineType': c.get('engineType') or '16k_en',
    }


def update_config(local_data_dir, body):
    cur = load_config(local_data_dir)
    if 'appId' in body and str(body['appId']).strip():
        cur['appId'] = str(body['appId']).strip()
    if 'secretId' in body and str(body['secretId']).strip() and '*' not in str(body['secretId']):
        cur['secretId'] = str(body['secretId']).strip()
    if 'secretKey' in body and str(body['secretKey']).strip() and '*' not in str(body['secretKey']):
        cur['secretKey'] = str(body['secretKey']).strip()
    if 'enabled' in body:
        cur['enabled'] = bool(body['enabled'])
    cur.setdefault('engineType', '16k_en')
    cur.setdefault('enabled', True)
    save_config(local_data_dir, cur)
    return public_config(local_data_dir)


def pcm_from_file(audio_path):
    """把任意常见音频文件（m4a/mp3/wav/caf）用 macOS 原生 afconvert 转成 16kHz 16bit 单声道裸 PCM。"""
    if not audio_path or not os.path.isfile(audio_path):
        raise ValueError('录音文件不存在：%s' % audio_path)
    tmp = os.path.join(tempfile.gettempdir(), 'parrot_soe_%d_%s.wav' % (os.getpid(), uuid.uuid4().hex[:8]))
    try:
        r = subprocess.run(['/usr/bin/afconvert', '-f', 'WAVE', '-d', 'LEI16@16000', '-c', '1', audio_path, tmp],
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
        if r.returncode != 0 or not os.path.isfile(tmp):
            raise RuntimeError('音频转码失败：' + r.stderr.decode('utf-8', 'replace')[:200])
        with open(tmp, 'rb') as f:
            raw = f.read()
        # 解析 RIFF chunk 找到 data 区
        pos = 12
        while pos + 8 <= len(raw):
            cid = raw[pos:pos + 4]
            csize = struct.unpack('<I', raw[pos + 4:pos + 8])[0]
            if cid == b'data':
                return raw[pos + 8:pos + 8 + csize]
            pos += 8 + csize + (csize & 1)
        raise RuntimeError('WAV 中未找到 PCM data 块')
    finally:
        try:
            os.remove(tmp)
        except OSError:
            pass


def pcm_from_wav_bytes(data):
    """直接解析客户端上送的 16kHz 16bit 单声道 WAV 字节。"""
    if not data or data[:4] != b'RIFF':
        raise ValueError('不是有效的 WAV 数据')
    pos = 12
    fmt_rate, fmt_bits, fmt_ch = 16000, 16, 1
    while pos + 8 <= len(data):
        cid = data[pos:pos + 4]
        csize = struct.unpack('<I', data[pos + 4:pos + 8])[0]
        if cid == b'fmt ':
            fmt_ch, fmt_rate, _br, _ba, fmt_bits = struct.unpack('<HHIIH', data[pos + 8:pos + 22])
        elif cid == b'data':
            pcm = data[pos + 8:pos + 8 + csize]
            if fmt_rate == 16000 and fmt_bits == 16 and fmt_ch == 1:
                return pcm
            # 非标准格式交给临时 WAV + afconvert 重采样
            tmp_in = os.path.join(tempfile.gettempdir(), 'parrot_soe_in_%s.wav' % uuid.uuid4().hex[:8])
            try:
                with open(tmp_in, 'wb') as f:
                    f.write(data)
                return pcm_from_file(tmp_in)
            finally:
                try:
                    os.remove(tmp_in)
                except OSError:
                    pass
        pos += 8 + csize + (csize & 1)
    raise ValueError('WAV 缺少 data 数据块')


def clean_ref_text(text):
    t = re.sub(r'\s+', ' ', (text or '').strip())
    # SOE 参考文本只保留英文单词、撇号与基本标点
    return t


def evaluate_pcm(pcm_bytes, ref_text, cfg, timeout=30, eval_mode=None):
    """调用腾讯云 SOE-N WebSocket 接口，返回标准化评分结果 dict。"""
    import websocket
    app_id = str(cfg.get('appId') or '').strip()
    secret_id = str(cfg.get('secretId') or '').strip()
    secret_key = str(cfg.get('secretKey') or '').strip()
    if not (app_id and secret_id and secret_key):
        raise ValueError('尚未配置腾讯云口语评测密钥（AppID / SecretId / SecretKey）')

    ref_text = clean_ref_text(ref_text)
    if not ref_text:
        raise ValueError('参考文本为空，无法评测')
    word_count = len(ref_text.split())
    if eval_mode is None:
        eval_mode = 2 if word_count > 28 else 1

    now = int(time.time())
    params = {
        'appid': app_id,
        'secretid': secret_id,
        'timestamp': now,
        'expired': now + 3600,
        'nonce': now + int(uuid.uuid4().int % 1000),
        'server_engine_type': cfg.get('engineType') or '16k_en',
        'text_mode': 0,
        'rec_mode': 0,
        'ref_text': ref_text,
        'keyword': '',
        'eval_mode': eval_mode,
        'score_coeff': '1.0',
        'sentence_info_enabled': 1,
        'voice_format': 0,
        'voice_id': str(uuid.uuid4()),
    }
    sorted_items = sorted(params.items(), key=lambda kv: kv[0])
    # 官方协议：'soe.cloud.tencent.com/soe/api/' + appid + '?' + 除 appid 外参数按字典序 k=v&...（值不编码）
    sign_str = HOST + PATH_PREFIX + app_id + '?' + '&'.join(
        '%s=%s' % (k, v) for k, v in sorted_items if k != 'appid')
    sig = base64.b64encode(hmac.new(secret_key.encode('utf-8'), sign_str.encode('utf-8'), hashlib.sha1).digest()).decode('utf-8')

    qs = '&'.join('%s=%s' % (k, urllib.parse.quote(str(v), safe='')) for k, v in sorted_items)
    ws_url = 'wss://%s%s%s?%s&signature=%s' % (HOST, PATH_PREFIX, app_id, qs, urllib.parse.quote(sig, safe=''))

    # 显式禁用环境代理，避免本地 Clash 拦截或干扰长连接
    ws = websocket.create_connection(ws_url, timeout=timeout, no_proxy=[HOST])
    last_obj = None
    try:
        ws.settimeout(timeout)
        # 200ms 一帧 = 6400 字节
        chunk = 6400
        for off in range(0, len(pcm_bytes), chunk):
            ws.send_binary(pcm_bytes[off:off + chunk])
            time.sleep(0.025)
        ws.send(json.dumps({'type': 'end'}))
        deadline = time.time() + timeout
        while time.time() < deadline:
            ws.settimeout(max(2, min(timeout, deadline - time.time())))
            raw = ws.recv()
            if not raw:
                continue
            obj = json.loads(raw)
            if obj.get('code') != 0:
                raise RuntimeError('SOE 返回错误 code=%s: %s' % (obj.get('code'), str(obj.get('message'))[:200]))
            if obj.get('final') == 1:
                last_obj = obj
                break
            if obj.get('result') is not None:
                last_obj = obj
        if not last_obj:
            raise RuntimeError('SOE 评测超时未返回最终结果')
    finally:
        try:
            ws.close()
        except Exception:  # noqa
            pass

    res = last_obj.get('result') or {}
    words_out = []
    tag_names = {0: 'match', 1: 'extra', 2: 'missing', 3: 'wrong', 4: 'unrecorded'}
    for w in (res.get('Words') or []):
        ref_w = str(w.get('ReferenceWord') or w.get('Word') or '')
        clean_w = re.sub(r'_\d+$', '', ref_w).strip()
        tag = int(w.get('MatchTag') if w.get('MatchTag') is not None else 0)
        phones = []
        for ph in (w.get('PhoneInfos') or [])[:12]:
            phones.append({
                'phone': str(ph.get('Phone') or ''),
                'refPhone': str(ph.get('ReferencePhone') or ''),
                'accuracy': round(float(ph.get('PronAccuracy') or 0), 1),
                'stress': int(ph.get('Stress') if ph.get('Stress') is not None else 0),
                'detectedStress': int(ph.get('DetectedStress') if ph.get('DetectedStress') is not None else 0),
                'matchTag': int(ph.get('MatchTag') if ph.get('MatchTag') is not None else 0),
            })
        words_out.append({
            'word': clean_w,
            'refWord': ref_w,
            'accuracy': round(float(w.get('PronAccuracy') or 0), 1),
            'fluency': round(float(w.get('PronFluency') or 0) * 100.0, 1),
            'matchTag': tag,
            'tagName': tag_names.get(tag, 'match'),
            'beginMs': int(w.get('MemBeginTime') or 0),
            'endMs': int(w.get('MemEndTime') or 0),
            'phones': phones,
        })

    accuracy = round(float(res.get('PronAccuracy') or 0), 1)
    fluency = round(float(res.get('PronFluency') or 0) * 100.0, 1)
    completion = round(float(res.get('PronCompletion') or 0) * 100.0, 1)
    overall = round(float(res.get('SuggestedScore') or 0), 1)
    counted_words = [w for w in words_out if w['matchTag'] != 1]
    low_words = [w['word'] for w in counted_words if w['matchTag'] in (2, 3) or (w['accuracy'] < 70 and w['matchTag'] != 1)]
    extra_words = [w['word'] for w in words_out if w['matchTag'] == 1]
    if overall >= 85:
        grade = '优秀'
    elif overall >= 75:
        grade = '良好'
    elif overall >= 60:
        grade = '合格'
    else:
        grade = '需加强'

    return {
        'ok': True,
        'provider': 'tencent-soe',
        'engineType': params['server_engine_type'],
        'refText': ref_text,
        'overall': overall,
        'suggestedScore': overall,
        'accuracy': accuracy,
        'fluency': fluency,
        'completion': completion,
        'grade': grade,
        'words': words_out,
        'lowWords': low_words,
        'extraWords': extra_words,
        'durationSec': round(len(pcm_bytes) / 32000.0, 2),
        'evalMode': eval_mode,
    }
