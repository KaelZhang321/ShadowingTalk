#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.0 后端新流水线单元测试（仅用标准库，不读取真实密钥、不联网）：
运行：python3 server/test_v16_pipeline.py
"""
import importlib.util
import json
import os
import stat
import struct
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, HERE)

spec = importlib.util.spec_from_file_location('F', os.path.join(REPO, 'tools', 'fetch_youtube_corpus.py'))
F = importlib.util.module_from_spec(spec)
spec.loader.exec_module(F)

import subtitle_pipeline as sp  # noqa: E402
import soe_client  # noqa: E402
import zh_translate  # noqa: E402


def make_wav16k(seconds=1.0):
    n = int(16000 * seconds)
    pcm = b'\x01\x00' * n
    hdr = b'RIFF' + struct.pack('<I', 36 + len(pcm)) + b'WAVEfmt ' + struct.pack('<IHHIIHH', 16, 1, 1, 16000, 32000, 2, 16) + b'data' + struct.pack('<I', len(pcm))
    return hdr + pcm, pcm


class SubtitlePipelineTests(unittest.TestCase):
    def test_speaker_label_stripped_and_curly_quote_kept(self):
        t, arrow = sp.normalize_caption_text(">> JEFF POSNICK: Hey, everybody. It’s great.", F)
        self.assertEqual(t, "Hey, everybody. It's great.")
        self.assertTrue(arrow)
        t2, _ = sp.normalize_caption_text('Transcriber: Jane Doe Reviewer: John', F)
        self.assertEqual(t2, '')

    def test_local_window_alignment_and_no_tail_bleed(self):
        human = [
            {'start': 10349, 'dur': 1000, 'text': 'JEFF POSNICK: Hey, everybody.'},
            {'start': 11349, 'dur': 2681, 'text': "Welcome to this week's show of YouTube Developers Live."},
            {'start': 14030, 'dur': 2150, 'text': "I'm Jeff Posnick coming to you from New York City."},
            {'start': 16180, 'dur': 3240, 'text': "I'm a member of the Developer Relations team."},
        ]
        asr = [
            {'w': 'hey', 't': 10240}, {'w': 'everybody', 't': 10400}, {'w': 'welcome', 't': 11200},
            {'w': 'to', 't': 11440}, {'w': 'this', 't': 11639}, {'w': "week's", 't': 11799},
            {'w': 'show', 't': 12080}, {'w': 'of', 't': 12400}, {'w': 'youtube', 't': 12559},
            {'w': 'developers', 't': 13080}, {'w': 'live', 't': 13599},
        ]
        asr += [
            {'w': "i'm", 't': 14040},
            {'w': 'jeff', 't': 14200}, {'w': 'posnik', 't': 14480}, {'w': 'coming', 't': 14879},
            {'w': 'to', 't': 15040}, {'w': 'you', 't': 15160}, {'w': 'from', 't': 15280},
            {'w': 'new', 't': 15440}, {'w': 'york', 't': 15519}, {'w': 'city', 't': 15719},
            {'w': 'uh', 't': 16320}, {'w': "i'm", 't': 16400}, {'w': 'a', 't': 16520},
            {'w': 'member', 't': 16640}, {'w': 'of', 't': 16840}, {'w': 'the', 't': 16960},
            {'w': 'developer', 't': 17359}, {'w': 'relations', 't': 17600}, {'w': 'team', 't': 18160},
        ]
        asr = sp.attach_asr_ends(asr)
        sents = sp.build_sentences(human, asr, F)
        self.assertGreaterEqual(len(sents), 4)
        # 第 1 句 Hey, everybody 对齐到 10.24s 附近，不再错配到 I'm Jeff 的 14.2s
        s0 = sents[0]
        self.assertEqual(s0['text'], 'Hey, everybody.')
        self.assertTrue(10000 <= s0['startMs'] <= 10350, s0)
        # Welcome 句尾绝不能越过下一句 I'm (14040ms) 的首词发声
        s1 = next(s for s in sents if s['text'].startswith('Welcome'))
        self.assertLess(s1['endMs'], 14040)
        self.assertGreater(s1['startMs'], 10900)
        # I'm Jeff 句必须在合理物理时长内说完 10 个词（>= 1.5s），且起点在 14s 左右
        s2 = next(s for s in sents if s['text'].startswith("I'm Jeff"))
        self.assertGreaterEqual(s2['durMs'], 1500)
        self.assertTrue(13700 <= s2['startMs'] <= 14200, s2)
        # 严格无重叠，且所有句子带 zh 字段
        for i in range(len(sents) - 1):
            self.assertLessEqual(sents[i]['endMs'], sents[i + 1]['startMs'])
        self.assertTrue(all('zh' in s for s in sents))
        self.assertFalse(any('JEFF POSNICK' in s['text'] for s in sents))

    def test_short_exclamation_not_dropped(self):
        human = [
            {'start': 1000, 'dur': 400, 'text': 'Yeah.'},
            {'start': 1600, 'dur': 2000, 'text': 'That is a wonderful idea for everyone.'},
        ]
        sents = sp.build_sentences(human, [], F)
        joined = ' '.join(s['text'] for s in sents)
        self.assertIn('Yeah.', joined)
        self.assertIn('wonderful idea', joined)


class SOEClientTests(unittest.TestCase):
    def test_wav_pcm_parse_and_non_wav_reject(self):
        data, pcm = make_wav16k(0.5)
        got = soe_client.pcm_from_wav_bytes(data)
        self.assertEqual(len(got), len(pcm))
        with self.assertRaises(ValueError):
            soe_client.pcm_from_wav_bytes(b'not a wav at all')

    def test_config_permissions_and_masking(self):
        with tempfile.TemporaryDirectory() as td:
            pub = soe_client.update_config(td, {
                'appId': '1234567890', 'secretId': 'AKIDTEST1234567890abcd',
                'secretKey': 'FAKE_SECRET_FOR_UNIT_TEST_ONLY_1234', 'engineType': '16k_en'})
            p = soe_client.config_path(td)
            mode = stat.S_IMODE(os.stat(p).st_mode)
            self.assertEqual(mode, 0o600)
            self.assertTrue(pub['configured'])
            self.assertIn('*', pub['secretIdMask'])
            self.assertNotIn('FAKE_SECRET', json.dumps(pub))
            # 掩码回传不覆盖原 secretKey
            pub2 = soe_client.update_config(td, {'secretKey': pub.get('secretIdMask', '') + '***'})
            self.assertTrue(pub2['configured'])
            self.assertEqual(soe_client.load_config(td)['secretKey'], 'FAKE_SECRET_FOR_UNIT_TEST_ONLY_1234')


class ZhTranslateTests(unittest.TestCase):
    def test_tagged_parse_partial(self):
        raw = '[1] 大家好。\n[2] This is English only\n[3] 欢迎收看节目。'
        m = zh_translate._parse_tagged(raw, 3)
        self.assertEqual(m, {0: '大家好。', 2: '欢迎收看节目。'})


if __name__ == '__main__':
    unittest.main(verbosity=2)
