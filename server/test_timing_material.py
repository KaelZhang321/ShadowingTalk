#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.8.0 分句时间轴修复、学习素材重生成与课程覆盖缓存的单元测试。"""
import json
import os
import time
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
for p in (os.path.join(ROOT, 'mac', '.cache', 'local-engine', 'engine_out', 'pydeps'),
          os.path.join(ROOT, 'server'), os.path.join(ROOT, 'tools')):
    if os.path.isdir(p) and p not in sys.path:
        sys.path.insert(0, p)

import subtitle_pipeline as sp  # noqa: E402

_spec_path = os.path.join(ROOT, 'tools', 'fetch_youtube_corpus.py')
import importlib.util  # noqa: E402
_spec = importlib.util.spec_from_file_location('fetch_youtube_corpus', _spec_path)
F = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(F)


class AsrWordReadTests(unittest.TestCase):
    def test_multi_word_seg_split_not_glued(self):
        d = {'events': [
            {'tStartMs': 18490, 'dDurationMs': 200, 'segs': [{'utf8': '\n'}]},
            {'tStartMs': 18500, 'dDurationMs': 1200, 'segs': [
                {'utf8': 'And', 'tOffsetMs': 0}, {'utf8': ' I just', 'tOffsetMs': 300},
                {'utf8': ' tried', 'tOffsetMs': 600},
            ]},
        ]}
        with tempfile.NamedTemporaryFile('w', suffix='.json3', delete=False) as f:
            json.dump(d, f)
            p = f.name
        try:
            words = F.read_asr_words(p)
            norms = [w['norm'] for w in words]
            self.assertIn('i', norms)
            self.assertIn('just', norms)
            self.assertNotIn('ijust', norms)
            i_idx = norms.index('i')
            self.assertLess(words[i_idx]['t'], words[i_idx + 1]['t'])
            self.assertGreaterEqual(words[i_idx]['end'] - words[i_idx]['t'], 50)
        finally:
            os.unlink(p)


class SegmentTimingTests(unittest.TestCase):
    def test_no_squished_windows_or_dur_mismatch(self):
        human = [
            {'start': 21920, 'dur': 3470, 'text': 'I did not use any technique to memorize the first list.'},
            {'start': 25390, 'dur': 2410, 'text': 'It was just pure repetition.'},
            # cue0 晚到 33.6s，真实发声其实在 27.8s–32.1s 附近（模拟字幕显示条滞后）
            {'start': 27800, 'dur': 4329, 'text': "But for the second list, I used the technique that you're about to learn."},
            {'start': 33000, 'dur': 3600, 'text': 'The next day I tried to recall the meanings of the words.'},
        ]
        asr_text = (
            "i did not use any technique to memorize the first list it was just pure repetition "
            "but for the second list i used the technique that you are about to learn the next day "
            "i tried to recall the meanings of the words"
        ).split()
        asr = [{'w': w, 'norm': w, 't': 22000 + i * 290} for i, w in enumerate(asr_text)]
        # 让第 2 句之后的词对齐落在真实语音位置（模拟字幕文本与 ASR 位置偏移）
        sents = F.segment_sentences(human, asr)
        self.assertGreaterEqual(len(sents), 3)
        for s in sents:
            self.assertEqual(s['durMs'], s['endMs'] - s['startMs'])
            self.assertGreaterEqual(s['endMs'] - s['startMs'], 800)
        for a, b in zip(sents, sents[1:]):
            self.assertLessEqual(a['endMs'], b['startMs'])

    def test_tiny_dangling_tail_merged_and_bye_for_now_not_07s(self):
        human = [
            {'start': 1000, 'dur': 2200, 'text': 'We need to finish this project together as a team.'},
            {'start': 3400, 'dur': 900, 'text': 'And that is...'},
        ]
        sents = F.segment_sentences(human, [])
        self.assertEqual(len(sents), 1)
        self.assertIn('And that is...', sents[0]['text'])
        self.assertEqual(sents[0]['durMs'], sents[0]['endMs'] - sents[0]['startMs'])

    def test_polish_course_timings_repairs_squished_keeps_short_exclamation(self):
        v = {
            'id': 'demo1', 'title': 'Demo', 'durationSec': 60,
            'sections': [{'id': 'demo1-01', 'n': 1, 'startMs': 1000, 'endMs': 20000, 'sentences': [
                {'text': 'This is a normal complete sentence spoken clearly.', 'startMs': 1000, 'endMs': 4500,
                 'durMs': 3500, 'zh': '这是正常的句子', 'words': [{'w': w, 't': 200 + i * 500} for i, w in enumerate('This is a normal complete sentence spoken clearly'.split())], 'changes': [], 'chunks': []},
                {'text': 'not only can we change your happiness we can change everything at the same time',
                 'startMs': 37410, 'endMs': 37930, 'durMs': 700, 'zh': '我们可以改变一切',
                 'words': [{'w': w, 't': min(340, 140 + i * 40)} for i, w in enumerate('not only can we change your happiness we can change everything at the same time'.split())], 'changes': [], 'chunks': []},
            ]}, {'id': 'demo1-02', 'n': 2, 'startMs': 43000, 'endMs': 52000, 'sentences': [
                {'text': 'Now let us look at the next important idea together.', 'startMs': 43000, 'endMs': 47000,
                 'durMs': 4000, 'zh': '', 'words': [{'w': w, 't': 100 + i * 450} for i, w in enumerate('Now let us look at the next important idea together'.split())], 'changes': [], 'chunks': []},
            ]}],
        }
        out, n_fixed = sp.polish_course_timings(v, F)
        self.assertGreaterEqual(n_fixed, 1)
        flat = sp.flat_sentences(out)
        for s in flat:
            self.assertEqual(s['durMs'], s['endMs'] - s['startMs'])
        broken = next(s for s in flat if 'not only' in s['text'])
        self.assertGreater(broken['endMs'] - broken['startMs'], 2200)
        self.assertEqual(broken['zh'], '我们可以改变一切')
        for a, b in zip(flat, flat[1:]):
            self.assertLessEqual(a['endMs'], b['startMs'])


class MaterialStudioTests(unittest.TestCase):
    def _mock_app(self, tmp):
        import types
        mod = types.SimpleNamespace()
        mod.F = F
        mod.LOCAL_MAC = True
        mod.LOCAL_DATA_DIR = tmp
        mod.SERVER_VERSION = '1.6.0'
        mod.VIDEO_IDS = ['vidTest01']
        mod.STATE = {'videos': {'vidTest01': self._course()}, 'cache': tmp}
        mod.llm_status = lambda: {'configured': True, 'model': 'deepseek-chat', 'base': 'https://api.deepseek.com/v1', 'isLocal': False}
        mod.MEDIA = {}
        mod.find_local_media = lambda vid: None
        mod.llm_ready = lambda: True
        mod.LLM = {'base': 'https://api.deepseek.com/v1', 'key': 'sk-secret123456', 'model': 'deepseek-chat'}
        mod.persist_local_custom_courses = lambda: None
        return mod

    def _course(self):
        sents = []
        for i in range(6):
            st = 1000 + i * 3800
            txt = 'Sentence number %d has enough words to read naturally.' % (i + 1)
            sents.append({'text': txt, 'startMs': st, 'endMs': st + 3200, 'durMs': 3200,
                          'words': sp and F.segment_sentences([{'start': st, 'dur': 3200, 'text': txt}], [])[0]['words'],
                          'changes': [], 'chunks': [], 'zh': '第 %d 句' % (i + 1)})
        return {'id': 'vidTest01', 'title': 'Test Course', 'durationSec': 60, 'sections': [
            {'n': 1, 'sentences': sents}
        ]}

    def test_validate_and_override_roundtrip(self):
        import material_studio as ms
        with tempfile.TemporaryDirectory() as tmp:
            app = self._mock_app(tmp)
            c = self._course()
            c['aiLessons'] = [{'startMs': 1000, 'english': 'x', 'zh': '测试'}]
            saved = ms.save_course_override(app, c)
            self.assertEqual(saved['sections'][0]['n'], 1)
            self.assertTrue(os.path.isfile(os.path.join(tmp, 'course_overrides.json')))
            self.assertTrue(os.stat(os.path.join(tmp, 'course_overrides.json')).st_mode & 0o400)
            # 模拟重启后内存为空再加载覆盖
            app2 = self._mock_app(tmp)
            app2.STATE['videos'] = {'vidTest01': self._course()}
            n = ms.load_course_overrides(app2)
            self.assertEqual(n, 1)
            self.assertEqual(app2.STATE['videos']['vidTest01']['aiLessons'][0]['zh'], '测试')
            # 拒绝非目录课程注入
            with self.assertRaises(ValueError):
                ms.save_course_override(app, {'id': 'evil_id_99', 'sections': [{'n': 1, 'sentences': [{'text': 'hello', 'startMs': 0, 'endMs': 1000}]}]})

    def test_resolve_llm_cfg_remote_uses_independent_dict_and_validates_key(self):
        import material_studio as ms
        app = self._mock_app('/tmp')
        mode, cfg, label = ms.resolve_llm_cfg(app, {'modelSource': 'remote_llm', 'model': 'deepseek-chat'}, for_zh=False)
        self.assertEqual(mode, 'openai')
        self.assertEqual(cfg['base'], 'https://api.deepseek.com/v1')
        self.assertEqual(cfg['key'], 'sk-secret123456')
        # 自定义远端 base 不复用服务端 DeepSeek 的 Key
        mode2, cfg2, _ = ms.resolve_llm_cfg(app, {'modelSource': 'remote_llm', 'llmBase': 'https://other.example.com/v1', 'model': 'm2', 'llmKey': 'sk-other-key-9999'}, for_zh=False)
        self.assertEqual(cfg2['key'], 'sk-other-key-9999')
        with self.assertRaises(ValueError):
            ms.resolve_llm_cfg(app, {'modelSource': 'remote_llm', 'llmBase': 'https://other.example.com/v1', 'model': 'm2'}, for_zh=False)

    def test_sents_from_ranges_no_overlap_consistent_dur(self):
        import material_studio as ms
        toks = [{'w': w, 'norm': w.lower().strip('.'), 't_est': 1000 + i * 300}
                for i, w in enumerate('We are going to learn English together today and make great progress.'.split())]
        times = [1000 + i * 300 for i in range(len(toks))]
        sents = ms._sents_from_ranges(toks, times, [(0, 2), (2, 3), (3, len(toks))])
        for s in sents:
            self.assertEqual(s['durMs'], s['endMs'] - s['startMs'])
        for a, b in zip(sents, sents[1:]):
            self.assertLessEqual(a['endMs'], b['startMs'])

    def test_llm_inclusive_ranges_exact_coverage_and_no_single_word_sentences(self):
        import material_studio as ms
        # 1..150 块拆成闭区间 [1,10], [11,25] 等，验证全局半开区间精确无缝覆盖
        raw = [(1, 10), (11, 25), (26, 60), (62, 100), (100, 130)]
        g = ms._local_ranges_to_global(raw, 300, 450)
        cur = 300
        for a, b in g:
            self.assertEqual(a, cur)
            self.assertLess(b, 451)
            cur = b
        self.assertEqual(cur, 450)

        # 相邻半开区间不得串联合并成一句
        toks2 = [{'w': 'word', 'norm': 'word', 't_est': 5000 + i * 260} for i in range(60)]
        times2 = [5000 + i * 260 for i in range(60)]
        s2 = ms._sents_from_ranges(toks2, times2, [(0, 18), (18, 38), (38, 60)])
        self.assertEqual(len(s2), 3, '相邻半开区间被错误合并: %d 句' % len(s2))

        # 50 个词，LLM 给出导致 1 词缝隙的相邻闭区间 → 不得产生 1 词孤立句
        words = ['right', 'now', 'we', 'are', 'talking', 'about', 'the', 'science', 'of', 'mind']
        toks = [{'w': w, 'norm': w, 't_est': i * 260} for i, w in enumerate(words * 5)]
        times = [i * 260 for i in range(len(toks))]
        ranges = [(0, 4), (5, 12), (13, 19), (21, 30), (31, 36), (37, 50)]
        sents = ms._sents_from_ranges(toks, times, ranges)
        joined = ' '.join(s['text'] for s in sents)
        self.assertIn('right', joined.lower())
        self.assertIn('mind', joined.lower())
        for s in sents:
            self.assertEqual(s['durMs'], s['endMs'] - s['startMs'])
            wc = len(s['text'].split())
            self.assertFalse(wc == 1 and s['durMs'] < 1500, '存在单词短句: %r %dms' % (s['text'], s['durMs']))

    def test_start_regenerate_llm_end_to_end_with_mock_chat(self):
        import material_studio as ms
        with tempfile.TemporaryDirectory() as tmp:
            app = self._mock_app(tmp)
            orig_chat = ms._run_llm_chat
            orig_fetch = None
            try:
                def fake_chat(mode, cfg_or_base, sys_p, user_p, model_label, timeout=120, max_tokens=2000):
                    if 'JSON 数组' in sys_p and '起始序号' in sys_p:
                        # 每块 150 词内输出两段
                        import re as _re
                        m = _re.search(r'覆盖到最后一个词序号 (\d+)', sys_p)
                        endn = int(m.group(1)) if m else 20
                        half = max(1, endn // 2)
                        return json.dumps([[1, half], [half + 1, endn]]), model_label
                    return '测试译文', model_label
                ms._run_llm_chat = fake_chat
                # 禁止联网拉字幕，让 _run_subtitles_llm 用本地 mock 词流：直接 mock F.cue_tokens 路径较复杂，
                # 这里只测 lessons + zh（字幕保持）+ 服务器持久化
                jid = ms.start_regenerate(app, {
                    'id': 'vidTest01', 'engine': 'llm', 'modelSource': 'local_ollama', 'model': 'qwen2.5:14b',
                    'tasks': ['zh', 'lessons'], 'zhForce': False, 'lessonScope': 'section', 'sectionN': 1,
                    'cacheServer': True, 'downloadAudio': False,
                })
                for _ in range(100):
                    j = ms.get_job(jid)
                    if j and j['status'] in ('done', 'error'):
                        break
                    time.sleep(0.1)
                self.assertEqual(j['status'], 'done', j.get('message'))
                self.assertEqual(j['stats']['aiLessons'], 6)
                saved_vid = app.STATE['videos']['vidTest01']
                self.assertEqual(len(saved_vid.get('aiLessons') or []), 6)
                self.assertIn('vidTest01', ms.OVERRIDES['ids'])
            finally:
                ms._run_llm_chat = orig_chat


if __name__ == '__main__':
    unittest.main()
