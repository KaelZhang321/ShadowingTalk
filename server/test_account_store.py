#!/usr/bin/env python3
# -*- coding: utf-8 -*-
import os
import tempfile
import unittest

from account_store import AccountError, AccountStore


class TestAccountStore(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.store = AccountStore(os.path.join(self.tmp.name, 'accounts.sqlite'))

    def tearDown(self):
        self.store.close()
        self.tmp.cleanup()

    def test_register_login_me_logout(self):
        res = self.store.register('User@Example.com', 'secret123', 'Kael')
        self.assertEqual(res['user']['email'], 'user@example.com')
        self.assertEqual(res['user']['username'], 'Kael')
        self.assertTrue(res['token'])
        self.assertEqual(self.store.authenticate(res['token'])['id'], res['user']['id'])

        # 重复邮箱
        with self.assertRaises(AccountError) as cm:
            self.store.register('user@example.com', 'secret123')
        self.assertEqual(cm.exception.code, 'email_taken')

        # 错误密码
        with self.assertRaises(AccountError) as cm:
            self.store.login('user@example.com', 'wrongpass')
        self.assertEqual(cm.exception.status, 401)

        ok = self.store.login('USER@example.com', 'secret123')
        self.assertEqual(ok['user']['id'], res['user']['id'])
        self.assertTrue(self.store.logout(ok['token']))
        self.assertIsNone(self.store.authenticate(ok['token']))

    def test_invalid_email_and_weak_password(self):
        with self.assertRaises(AccountError) as cm:
            self.store.register('bad-email', 'secret123')
        self.assertEqual(cm.exception.code, 'invalid_email')
        with self.assertRaises(AccountError) as cm:
            self.store.register('a@b.com', '123')
        self.assertEqual(cm.exception.code, 'weak_password')

    def test_progress_push_pull_lww(self):
        res = self.store.register('u@example.com', 'secret123')
        uid = res['user']['id']
        self.assertFalse(self.store.get_progress(uid)['hasData'])

        p1 = self.store.push_progress(uid, {'progress': {'scores': [1]}}, updated_at=1000, device='mac', platform='macOS')
        self.assertTrue(p1['accepted'])
        self.assertEqual(p1['revision'], 1)
        got = self.store.get_progress(uid)
        self.assertTrue(got['hasData'])
        self.assertEqual(got['payload']['progress']['scores'], [1])
        self.assertEqual(got['revision'], 1)

        # 旧时间戳不覆盖新快照
        p_old = self.store.push_progress(uid, {'progress': {'scores': [0]}}, updated_at=900)
        self.assertFalse(p_old['accepted'])
        self.assertEqual(self.store.get_progress(uid)['payload']['progress']['scores'], [1])

        # 新时间戳接受，revision 递增
        p2 = self.store.push_progress(uid, {'progress': {'scores': [2]}}, updated_at=2000, device='iphone', platform='iOS')
        self.assertTrue(p2['accepted'])
        self.assertEqual(p2['revision'], 2)
        got2 = self.store.get_progress(uid)
        self.assertEqual(got2['payload']['progress']['scores'], [2])
        self.assertEqual(got2['platform'], 'iOS')

        # force 可强制覆盖（同时间戳或更旧）
        p3 = self.store.push_progress(uid, {'progress': {'scores': [3]}}, updated_at=1500, force=True)
        self.assertTrue(p3['accepted'])
        self.assertEqual(self.store.get_progress(uid)['payload']['progress']['scores'], [3])

    def test_per_user_cloud_token_and_migration(self):
        u1 = self.store.register('a@example.com', 'secret123', 'A')
        u2 = self.store.register('b@example.com', 'secret123', 'B')
        self.assertTrue(len(u1['cloudToken']) >= 32)
        self.assertTrue(len(u2['cloudToken']) >= 32)
        self.assertNotEqual(u1['cloudToken'], u2['cloudToken'])

        # Login returns the same persistent per-user cloudToken
        login1 = self.store.login('a@example.com', 'secret123')
        self.assertEqual(login1['cloudToken'], u1['cloudToken'])

        # verify_cloud_token accepts cloudToken and active session token, rejects invalid
        self.assertEqual(self.store.verify_cloud_token(u1['cloudToken'])['id'], u1['user']['id'])
        self.assertEqual(self.store.verify_cloud_token(login1['token'])['id'], u1['user']['id'])
        self.assertIsNone(self.store.verify_cloud_token('invalid-token-value-1234567890'))


if __name__ == '__main__':
    unittest.main()
