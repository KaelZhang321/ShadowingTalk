#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""本地视频上传、目录托管校验、一站式内容生成与安全删除单测。"""
import json
import os
import shutil
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import app as app_mod  # noqa: E402
import local_import  # noqa: E402
import local_video  # noqa: E402
import material_studio  # noqa: E402


SAMPLE_SRT = """1
00:00:00,500 --> 00:00:03,200
Hello everyone, welcome back to our English podcast.

2
00:00:03,500 --> 00:00:06,800
Today we are going to talk about building better daily habits.

3
00:00:07,200 --> 00:00:10,900
Small improvements compound remarkably over time when you stay consistent.
"""


class LocalVideoPipelineTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='st_local_video_test_')
        self.data_dir = os.path.join(self.tmp, 'local_engine')
        self.video_dir = os.path.join(self.tmp, 'ShadowingTalkVideo')
        os.makedirs(self.data_dir, exist_ok=True)
        os.makedirs(self.video_dir, exist_ok=True)
        for sub in ('media', 'subs', 'covers', 'video'):
            os.makedirs(os.path.join(self.data_dir, sub), exist_ok=True)

        self._orig_local_mac = app_mod.LOCAL_MAC
        self._orig_data_dir = app_mod.LOCAL_DATA_DIR
        self._orig_videos = dict(app_mod.STATE['videos'])
        self._orig_video_ids = list(app_mod.VIDEO_IDS)
        self._orig_custom_ids = list(app_mod.CUSTOM_IDS)
        self._orig_local_media = dict(app_mod.LOCAL_MEDIA)
        self._orig_llm = dict(app_mod.LLM)

        app_mod.LOCAL_MAC = True
        app_mod.LOCAL_DATA_DIR = self.data_dir
        app_mod.LLM.update({'base': '', 'key': '', 'model': 'qwen2.5:14b'})
        local_video.save_video_config(self.data_dir, self.video_dir)
        local_import.init({
            'F': app_mod.F,
            'media_dir': os.path.join(self.data_dir, 'media'),
            'subs_dir': os.path.join(self.data_dir, 'subs'),
            'asr_runtime_dir': os.path.join(self.tmp, 'asr'),
            'on_course_ready': app_mod.register_local_custom_course,
            'on_after_custom_ready': lambda v: None,
            'on_local_video_asr_ready': lambda jid, v, ctx: local_video.finalize_local_video_course(app_mod, jid, v, ctx),
        })

    def tearDown(self):
        app_mod.LOCAL_MAC = self._orig_local_mac
        app_mod.LOCAL_DATA_DIR = self._orig_data_dir
        app_mod.STATE['videos'].clear()
        app_mod.STATE['videos'].update(self._orig_videos)
        app_mod.VIDEO_IDS[:] = self._orig_video_ids
        app_mod.CUSTOM_IDS[:] = self._orig_custom_ids
        app_mod.LOCAL_MEDIA.clear()
        app_mod.LOCAL_MEDIA.update(self._orig_local_media)
        app_mod.LLM.clear()
        app_mod.LLM.update(self._orig_llm)
        shutil.rmtree(self.tmp, ignore_errors=True)

    def _make_dummy_files(self, name='demo_hevc.mov'):
        vp = os.path.join(self.video_dir, name)
        with open(vp, 'wb') as f:
            # 故意写入非 avc1（模拟 HEVC/MOV），验证绝不会被误删
            f.write(b'\x00\x00\x00\x18ftypqt  hvc1' + b'\x00' * 16384)
        ap = os.path.join(self.tmp, 'audio.m4a')
        with open(ap, 'wb') as f:
            f.write(b'\x00\x00\x00\x18ftypM4A ' + b'\x00' * 40000)
        cp = os.path.join(self.tmp, 'cover.jpg')
        with open(cp, 'wb') as f:
            f.write(b'\xff\xd8\xff\xe0' + b'\x00' * 2048)
        return vp, ap, cp

    def _wait_job(self, job_id, timeout=10.0):
        deadline = time.time() + timeout
        while time.time() < deadline:
            j = local_import.get_job(job_id)
            if j and j.get('status') in ('done', 'error', 'need_asr'):
                return j
            time.sleep(0.05)
        self.fail('job timeout: ' + job_id)

    def test_video_config_and_managed_path_guard(self):
        cfg = local_video.load_video_config(self.data_dir)
        self.assertEqual(os.path.realpath(cfg['videoDir']), os.path.realpath(self.video_dir))
        inside = os.path.join(self.video_dir, 'test.mp4')
        outside = os.path.join(self.tmp, 'other_folder', 'secret.mp4')
        self.assertTrue(local_video.is_managed_video_path(inside, self.data_dir))
        self.assertFalse(local_video.is_managed_video_path(outside, self.data_dir))
        self.assertEqual(local_video.video_mime_for('clip.mov'), 'video/quicktime')
        self.assertEqual(local_video.video_mime_for('clip.m4v'), 'video/mp4')

    def test_import_with_srt_and_mock_llm_generates_all_and_preserves_hevc(self):
        vp, ap, cp = self._make_dummy_files('talk_hevc.mov')

        def fake_chat(mode, cfg, sys_p, user_p, mdl, timeout=120, max_tokens=2000):
            if '字幕翻译' in sys_p:
                lines = [ln for ln in user_p.splitlines() if ln.strip()]
                return '\n'.join('[%d] 测试中文译文%d' % (i + 1, i + 1) for i in range(len(lines))), 'mock-zh'
            lines = [ln for ln in user_p.splitlines() if ln.strip()]
            arr = []
            for i in range(len(lines)):
                arr.append({
                    'n': i + 1,
                    'zh': '精讲译文 %d' % (i + 1),
                    'grammar': '主谓宾核心句型 %d' % (i + 1),
                    'sound': '连读弱读提示 %d' % (i + 1),
                    'tip': '口语高频替换 %d' % (i + 1),
                    'keyPhrases': ['daily habits（日常习惯）'],
                })
            return json.dumps(arr, ensure_ascii=False), 'mock-chat'

        with mock.patch.object(local_video, 'resolve_auto_llm', return_value=('openai', {'base': 'http://127.0.0.1:9', 'key': 'k', 'model': 'mock'}, 'mock')), \
             mock.patch.object(material_studio, '_run_llm_chat', side_effect=fake_chat):
            jid = local_video.start_local_video_import(app_mod, {
                'videoId': 'imp_vtest001',
                'title': 'Daily Habits Talk',
                'videoPath': vp,
                'audioPath': ap,
                'coverPath': cp,
                'srt': SAMPLE_SRT,
                'autoEnrich': True,
                'videoMeta': {'codec': 'HEVC', 'width': 1920, 'height': 1080, 'durationSec': 12, 'mediaHash': 'abc123'},
            })
            j = self._wait_job(jid)
            self.assertEqual(j['status'], 'done', j)
            self.assertEqual(j['videoId'], 'imp_vtest001')

        v = app_mod.STATE['videos']['imp_vtest001']
        self.assertEqual(v['sourceType'], 'local_video')
        self.assertEqual(v['videoCodec'], 'HEVC')
        self.assertEqual(v['videoMime'], 'video/quicktime')
        self.assertFalse(v['noOriginalVideo'])
        self.assertEqual(len(v.get('aiLessons') or []), v['totalSentences'])
        self.assertEqual(v['enrichmentStatus']['state'], 'ready_full')
        self.assertEqual(v['aiLessons'][0]['keyPhrases'], ['daily habits（日常习惯）'])

        # 确认 local_video_file 不会删除 HEVC .mov 文件
        resolved = app_mod.local_video_file('imp_vtest001')
        self.assertEqual(resolved, vp)
        self.assertTrue(os.path.isfile(vp))

        # 确认 lite_video 保留关键字段并剥离重字段 aiLessons
        lite = app_mod.lite_video(v, yt_ok=False)
        self.assertNotIn('aiLessons', lite)
        self.assertEqual(lite['audioSource'], 'local')
        self.assertTrue(lite['audioPlayable'])
        self.assertEqual(lite['localVideoPath'], vp)

    def test_no_llm_graceful_degradation_and_safe_delete(self):
        vp, ap, cp = self._make_dummy_files('offline_clip.mp4')
        with mock.patch.object(local_video, 'resolve_auto_llm', return_value=None):
            jid = local_video.start_local_video_import(app_mod, {
                'videoId': 'imp_vtest002',
                'title': 'Offline Clip',
                'videoPath': vp,
                'audioPath': ap,
                'coverPath': cp,
                'srt': SAMPLE_SRT,
                'autoEnrich': True,
            })
            j = self._wait_job(jid)
            self.assertEqual(j['status'], 'done', j)

        v = app_mod.STATE['videos']['imp_vtest002']
        self.assertEqual(v['enrichmentStatus']['state'], 'needs_ai')

        # 路径重定位
        vp2 = os.path.join(self.video_dir, 'renamed_clip.mp4')
        shutil.copyfile(vp, vp2)
        res_upd = local_video.update_video_path(app_mod, 'imp_vtest002', vp2)
        self.assertTrue(res_upd['ok'])
        self.assertEqual(app_mod.STATE['videos']['imp_vtest002']['localVideoPath'], vp2)

        # 安全删除（同时删除受管目录内的副本）
        res_del = local_video.delete_local_course(app_mod, 'imp_vtest002', delete_video_file=True)
        self.assertTrue(res_del['deletedVideoFile'])
        self.assertFalse(os.path.isfile(vp2))
        self.assertNotIn('imp_vtest002', app_mod.STATE['videos'])
        # 原先未绑定的 vp 不受影响
        self.assertTrue(os.path.isfile(vp))

    def test_delete_refuses_unmanaged_path(self):
        unmanaged = os.path.join(self.tmp, 'outside.mp4')
        with open(unmanaged, 'wb') as f:
            f.write(b'\x00' * 8192)
        app_mod.STATE['videos']['imp_voutside'] = {
            'id': 'imp_voutside', 'title': 'Outside', 'customLocal': True,
            'sourceType': 'local_video', 'localVideoPath': unmanaged, 'sections': [],
        }
        app_mod.VIDEO_IDS.append('imp_voutside')
        app_mod.CUSTOM_IDS.append('imp_voutside')
        with self.assertRaises(ValueError):
            local_video.delete_local_course(app_mod, 'imp_voutside', delete_video_file=True)
        self.assertTrue(os.path.isfile(unmanaged))


if __name__ == '__main__':
    unittest.main()
