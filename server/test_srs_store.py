#!/usr/bin/env python3
# -*- coding: utf-8 -*-
import os
import tempfile
import unittest

from srs_store import FSRS6, SrsStore


class TestFSRS6Store(unittest.TestCase):
    def test_initial_and_cross_day_vectors(self):
        e = FSRS6()
        r1 = e.review({}, 3, now_ts=1000, day=20000)
        self.assertAlmostEqual(r1['stability'], 2.3065, places=4)
        self.assertAlmostEqual(r1['difficulty'], 2.118104, places=4)
        self.assertEqual(r1['dueDay'], 20002)
        # 到期复习：Hard(2) 与 Again(1) 都保持 dueDay=今天（与 Swift SrsDeck.grade 一致）
        hard = e.review(r1, 2, now_ts=2000, day=r1['dueDay'])
        again = e.review(r1, 1, now_ts=2000, day=r1['dueDay'])
        good = e.review(r1, 3, now_ts=2000, day=r1['dueDay'])
        self.assertEqual(hard['dueDay'], r1['dueDay'])
        self.assertEqual(again['dueDay'], r1['dueDay'])
        self.assertGreater(good['dueDay'], r1['dueDay'])
        self.assertLess(again['stability'], hard['stability'])
        self.assertLess(hard['stability'], good['stability'])
        self.assertAlmostEqual(good['stability'], 18.521754, places=3)
        with self.assertRaises(ValueError):
            e.review(r1, 4, day=20001)

    def test_merge_lww_and_tombstone_lifecycle(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, 'srs.json')
            st = SrsStore(path)
            c = {'id': 'word:abc', 'kind': 'word', 'front': 'apple', 'back': '苹果',
                 'dueDay': 20000, 'stability': 1.0, 'difficulty': 5.0, 'updatedAt': 100}
            live = st.merge([c])
            self.assertEqual(len(live), 1)
            # 更旧的写入不覆盖
            st.merge([dict(c, back='旧苹果', updatedAt=50)])
            self.assertEqual(st.all_cards()[0]['back'], '苹果')
            # TV 评分更新 updatedAt
            rated = st.rate('word:abc', 3, template=c, origin='tv')
            self.assertEqual(rated['originDevice'], 'tv')
            self.assertGreater(rated['updatedAt'], 100)
            # 删除产生墓碑：all_cards 带墓碑（供 GET 对端删除本地卡），merge 返回值只含有效卡
            merged = st.merge([], ['word:abc'])
            self.assertEqual(len(merged), 0)
            all_c = st.all_cards()
            self.assertEqual(len(all_c), 1)
            self.assertEqual(all_c[0]['front'], '')
            self.assertTrue(all_c[0]['deleted'])
            # 重载磁盘持久化后墓碑仍在
            st2 = SrsStore(path)
            self.assertTrue(st2.all_cards()[0].get('deleted'))
            # 比墓碑更新的卡片可重新激活（LWW 语义一致）
            revived = dict(c, front='apple', updatedAt=all_c[0]['updatedAt'] + 10)
            live2 = st2.merge([revived])
            self.assertEqual(len(live2), 1)
            self.assertFalse(live2[0].get('deleted', False))


if __name__ == '__main__':
    unittest.main()
