import os
import tempfile
import unittest

import video_sync_store as vss


class VideoSyncStoreTests(unittest.TestCase):
    def _sample_video(self, zh1="你好世界。", zh2=""):
        return {
            "id": "imp_v123456",
            "videoId": "imp_v123456",
            "title": "Sample Movie",
            "durationSec": 120,
            "level": "B1",
            "wpm": 135,
            "captionsKind": "本地视频 · Parakeet",
            "totalSentences": 2,
            "totalSections": 1,
            "localVideoPath": "/Users/alice/Pictures/ShadowingTalkVideo/movie.mp4",
            "thumbnail": "file:///tmp/cover.jpg",
            "sections": [
                {
                    "id": "imp_v123456-01",
                    "n": 1,
                    "startMs": 0,
                    "endMs": 4000,
                    "sentences": [
                        {"text": "Hello world.", "startMs": 100, "endMs": 1500, "durMs": 1400, "zh": zh1},
                        {"text": "How are you?", "startMs": 1700, "endMs": 3200, "durMs": 1500, "zh": zh2},
                    ],
                }
            ],
        }

    def test_push_check_pull_strips_local_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = vss.VideoSyncStore(tmp)
            md5 = "0123456789abcdef0123456789abcdef"
            self.assertIsNone(store.check(md5))
            self.assertIsNone(store.pull(md5))

            lessons = [
                {"startMs": 100, "endMs": 1500, "english": "Hello world.", "zh": "你好世界。", "grammar": "主谓结构", "sound": "连读", "tip": "问候", "keyPhrases": ["hello world"], "model": "qwen2.5:14b"},
                {"startMs": 1700, "endMs": 3200, "english": "How are you?", "zh": "你好吗？", "grammar": "特殊疑问句", "sound": "弱读 are", "tip": "寒暄", "keyPhrases": [], "model": "qwen2.5:14b"},
            ]
            mind_map = {"videoId": "imp_v123456", "title": "Sample Movie", "nodes": [{"title": "Intro"}]}

            summary = store.push(md5, self._sample_video("你好世界。", "你好吗？"), ai_lessons=lessons, mind_map=mind_map)
            self.assertEqual(summary["md5"], md5)
            self.assertEqual(summary["totalSentences"], 2)
            self.assertEqual(summary["zhDone"], 2)
            self.assertEqual(summary["lessonsDone"], 2)
            self.assertTrue(summary["hasMindMap"])
            self.assertEqual(summary["enrichmentState"], "ready_full")

            # Re-open from disk to verify persistence
            store2 = vss.VideoSyncStore(tmp)
            chk = store2.check(md5)
            self.assertIsNotNone(chk)
            self.assertEqual(chk["title"], "Sample Movie")

            pulled = store2.pull(md5)
            self.assertIsNotNone(pulled)
            self.assertEqual(pulled["video"]["localVideoPath"], "")
            self.assertEqual(pulled["video"]["thumbnail"], "")
            self.assertEqual(pulled["video"]["videoMd5"], md5)
            self.assertEqual(len(pulled["aiLessons"]), 2)
            self.assertEqual(pulled["mindMap"]["title"], "Sample Movie")

    def test_merge_preserves_llm_lessons_and_zh_over_fallback(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = vss.VideoSyncStore(tmp)
            md5 = "abcdefabcdefabcdefabcdefabcdefab"
            store.push(
                md5,
                self._sample_video("你好世界。", "你好吗？"),
                ai_lessons=[
                    {"startMs": 100, "endMs": 1500, "grammar": "LLM 精讲", "sound": "连读", "model": "qwen2.5:14b"},
                ],
            )
            # Push a partial/fallback update: must NOT overwrite the LLM card or erase zh2
            summary = store.push(
                md5,
                self._sample_video("你好世界。", ""),
                ai_lessons=[
                    {"startMs": 100, "endMs": 1500, "grammar": "本地兜底", "sound": "基础", "model": "local-fallback"},
                    {"startMs": 1700, "endMs": 3200, "grammar": "第二句精讲", "sound": "弱读", "model": "qwen2.5:14b"},
                ],
            )
            self.assertEqual(summary["lessonsDone"], 2)
            self.assertEqual(summary["zhDone"], 2)
            pulled = store.pull(md5)
            by_start = {c["startMs"]: c for c in pulled["aiLessons"]}
            self.assertEqual(by_start[100]["model"], "qwen2.5:14b")
            self.assertEqual(by_start[1700]["grammar"], "第二句精讲")
            self.assertEqual(pulled["video"]["sections"][0]["sentences"][1]["zh"], "你好吗？")

    def test_invalid_md5_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = vss.VideoSyncStore(tmp)
            with self.assertRaises(ValueError):
                store.push("../evil", self._sample_video())
            self.assertIsNone(store.check("not-an-md5"))
            self.assertIsNone(store.pull("../../../etc/passwd"))

    def test_save_and_read_extracted_audio_m4a(self):
        import io
        with tempfile.TemporaryDirectory() as tmp:
            store = vss.VideoSyncStore(tmp)
            md5 = "11223344556677889900aabbccddeeff"
            s0 = store.push(md5, self._sample_video("你好。", "再见。"))
            self.assertFalse(s0["hasAudio"])
            self.assertEqual(s0["audioSizeBytes"], 0)
            self.assertIsNone(store.audio_file_path(md5))

            fake_m4a = b"\x00\x00\x00\x18ftypM4A " + b"\xab" * 4096
            s1 = store.save_audio(md5, io.BytesIO(fake_m4a), len(fake_m4a))
            self.assertTrue(s1["hasAudio"])
            self.assertEqual(s1["audioSizeBytes"], len(fake_m4a))

            ap = store.audio_file_path(md5)
            self.assertIsNotNone(ap)
            with open(ap, "rb") as f:
                self.assertEqual(f.read(), fake_m4a)

            chk = store.check(md5)
            self.assertTrue(chk["hasAudio"])
            self.assertEqual(chk["audioSizeBytes"], len(fake_m4a))

            # Reject oversized upload (e.g. accidental raw video)
            with self.assertRaises(ValueError):
                store.save_audio(md5, io.BytesIO(b"x"), 500 * 1024 * 1024, max_bytes=1024)


if __name__ == "__main__":
    unittest.main()
