#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""账号与学习进度云同步存储（SQLite，跨 Mac / iOS / TV 共用）。

接口语义：
- 邮箱 + 密码注册/登录；密码使用 PBKDF2-HMAC-SHA256 加盐哈希，永不保存明文。
- 登录令牌只返回一次，数据库仅保存 SHA-256 摘要；Bearer Token 访问受保护接口。
- 每个账号保存一份最新学习进度快照（payload 为 JSON 对象），带 revision / updatedAt，
  默认按 updatedAt 最后写入胜出（LWW），避免旧设备离线补传覆盖新进度。
"""
import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import threading
import time

PBKDF2_ITERATIONS = 200_000
SESSION_TTL_SEC = 90 * 24 * 3600
EMAIL_RE = re.compile(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')


class AccountError(Exception):
    def __init__(self, message, code='bad_request', status=400):
        super().__init__(message)
        self.message = message
        self.code = code
        self.status = int(status)


def _now():
    return time.time()


def _hash_password(password, salt, iterations=PBKDF2_ITERATIONS):
    return hashlib.pbkdf2_hmac('sha256', password.encode('utf-8'), salt, int(iterations)).hex()


def _hash_token(token):
    return hashlib.sha256(token.encode('utf-8')).hexdigest()


def _norm_email(email):
    return str(email or '').strip().lower()


def _public_user(row):
    return {
        'id': row['id'],
        'email': row['email'],
        'username': row['username'] or row['email'].split('@')[0],
        'createdAt': float(row['created_at'] or 0),
    }


class AccountStore:
    def __init__(self, path):
        self.path = os.path.abspath(path)
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        self.lock = threading.RLock()
        self.conn = sqlite3.connect(self.path, check_same_thread=False, timeout=10)
        self.conn.row_factory = sqlite3.Row
        with self.lock:
            try:
                os.chmod(self.path, 0o600)
            except OSError:
                pass
            self.conn.execute('PRAGMA journal_mode=WAL')
            self.conn.execute('PRAGMA busy_timeout=5000')
            self.conn.execute('PRAGMA foreign_keys=ON')
            self.conn.executescript('''
            CREATE TABLE IF NOT EXISTS users (
                id TEXT PRIMARY KEY,
                email TEXT UNIQUE NOT NULL,
                username TEXT NOT NULL DEFAULT '',
                password_salt TEXT NOT NULL,
                password_hash TEXT NOT NULL,
                password_iter INTEGER NOT NULL,
                cloud_token TEXT NOT NULL DEFAULT '',
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS sessions (
                token_hash TEXT PRIMARY KEY,
                user_id TEXT NOT NULL,
                created_at REAL NOT NULL,
                expires_at REAL NOT NULL,
                last_seen_at REAL NOT NULL,
                platform TEXT NOT NULL DEFAULT '',
                device TEXT NOT NULL DEFAULT '',
                FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE
            );
            CREATE TABLE IF NOT EXISTS progress (
                user_id TEXT PRIMARY KEY,
                payload_json TEXT NOT NULL,
                revision INTEGER NOT NULL DEFAULT 1,
                updated_at REAL NOT NULL DEFAULT 0,
                device TEXT NOT NULL DEFAULT '',
                platform TEXT NOT NULL DEFAULT '',
                stored_at REAL NOT NULL DEFAULT 0,
                FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE
            );
            CREATE INDEX IF NOT EXISTS idx_sessions_user ON sessions(user_id);
            ''')
            self._migrate_cloud_tokens()
            self.conn.commit()

    def _migrate_cloud_tokens(self):
        cols = {row['name'] for row in self.conn.execute('PRAGMA table_info(users)').fetchall()}
        if 'cloud_token' not in cols:
            self.conn.execute("ALTER TABLE users ADD COLUMN cloud_token TEXT NOT NULL DEFAULT ''")
        self.conn.execute('CREATE INDEX IF NOT EXISTS idx_users_cloud_token ON users(cloud_token)')
        missing = self.conn.execute("SELECT id FROM users WHERE cloud_token IS NULL OR cloud_token = ''").fetchall()
        for row in missing:
            self.conn.execute('UPDATE users SET cloud_token = ? WHERE id = ?', (secrets.token_urlsafe(32), row['id']))

    def get_cloud_token(self, user_id):
        with self.lock:
            row = self.conn.execute('SELECT cloud_token FROM users WHERE id = ?', (user_id,)).fetchone()
            if row is None:
                return ''
            tok = str(row['cloud_token'] or '').strip()
            if not tok:
                tok = secrets.token_urlsafe(32)
                self.conn.execute('UPDATE users SET cloud_token = ? WHERE id = ?', (tok, user_id))
                self.conn.commit()
            return tok

    def verify_cloud_token(self, token):
        tok = str(token or '').strip()
        if len(tok) < 16:
            return None
        with self.lock:
            row = self.conn.execute('SELECT * FROM users WHERE cloud_token = ? LIMIT 1', (tok,)).fetchone()
            if row is not None and hmac.compare_digest(str(row['cloud_token'] or ''), tok):
                return _public_user(row)
        return self.authenticate(tok)

    def _issue_session(self, user_id, platform='', device=''):
        token = secrets.token_urlsafe(32)
        now = _now()
        expires = now + SESSION_TTL_SEC
        with self.lock:
            self.conn.execute(
                'INSERT INTO sessions(token_hash, user_id, created_at, expires_at, last_seen_at, platform, device) VALUES(?,?,?,?,?,?,?)',
                (_hash_token(token), user_id, now, expires, now, str(platform or '')[:40], str(device or '')[:120]))
            # 顺手清理过期会话
            self.conn.execute('DELETE FROM sessions WHERE expires_at <= ?', (now,))
            self.conn.commit()
        return token, expires

    def register(self, email, password, username='', platform='', device=''):
        email = _norm_email(email)
        password = str(password or '')
        username = str(username or '').strip()[:40]
        if not EMAIL_RE.match(email) or len(email) > 254:
            raise AccountError('请输入有效的邮箱地址', 'invalid_email', 400)
        if len(password) < 6 or len(password) > 128:
            raise AccountError('密码长度需为 6–128 位', 'weak_password', 400)
        if not username:
            username = email.split('@')[0][:40]
        uid = 'usr_' + secrets.token_hex(12)
        salt = secrets.token_bytes(16)
        pw_hash = _hash_password(password, salt)
        cloud_token = secrets.token_urlsafe(32)
        now = _now()
        with self.lock:
            try:
                self.conn.execute(
                    'INSERT INTO users(id,email,username,password_salt,password_hash,password_iter,cloud_token,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?)',
                    (uid, email, username, salt.hex(), pw_hash, PBKDF2_ITERATIONS, cloud_token, now, now))
                self.conn.commit()
            except sqlite3.IntegrityError:
                raise AccountError('该邮箱已注册，请直接登录', 'email_taken', 409)
            row = self.conn.execute('SELECT * FROM users WHERE id = ?', (uid,)).fetchone()
        token, expires = self._issue_session(uid, platform=platform, device=device)
        return {'token': token, 'cloudToken': cloud_token, 'expiresAt': expires, 'user': _public_user(row)}

    def login(self, email, password, platform='', device=''):
        email = _norm_email(email)
        password = str(password or '')
        with self.lock:
            row = self.conn.execute('SELECT * FROM users WHERE email = ?', (email,)).fetchone()
        if row is None:
            # 固定耗时假哈希，降低邮箱探测时序差异
            _hash_password(password, b'0' * 16, PBKDF2_ITERATIONS)
            raise AccountError('邮箱或密码不正确', 'invalid_credentials', 401)
        calc = _hash_password(password, bytes.fromhex(row['password_salt']), int(row['password_iter']))
        if not hmac.compare_digest(calc, row['password_hash']):
            raise AccountError('邮箱或密码不正确', 'invalid_credentials', 401)
        token, expires = self._issue_session(row['id'], platform=platform, device=device)
        cloud_token = self.get_cloud_token(row['id'])
        return {'token': token, 'cloudToken': cloud_token, 'expiresAt': expires, 'user': _public_user(row)}

    def logout(self, token):
        if not token:
            return False
        with self.lock:
            cur = self.conn.execute('DELETE FROM sessions WHERE token_hash = ?', (_hash_token(str(token)),))
            self.conn.commit()
            return cur.rowcount > 0

    def authenticate(self, token):
        if not token:
            return None
        th = _hash_token(str(token))
        now = _now()
        with self.lock:
            row = self.conn.execute(
                'SELECT u.*, s.expires_at FROM sessions s JOIN users u ON u.id = s.user_id WHERE s.token_hash = ? LIMIT 1',
                (th,)).fetchone()
            if row is None:
                return None
            if float(row['expires_at'] or 0) <= now:
                self.conn.execute('DELETE FROM sessions WHERE token_hash = ?', (th,))
                self.conn.commit()
                return None
            self.conn.execute('UPDATE sessions SET last_seen_at = ? WHERE token_hash = ?', (now, th))
            self.conn.commit()
            return _public_user(row)

    def get_progress(self, user_id):
        with self.lock:
            row = self.conn.execute('SELECT * FROM progress WHERE user_id = ?', (user_id,)).fetchone()
        if row is None:
            return {'hasData': False, 'revision': 0, 'updatedAt': 0, 'device': '', 'platform': '', 'payload': None}
        try:
            payload = json.loads(row['payload_json'])
        except Exception:
            payload = None
        return {
            'hasData': isinstance(payload, dict),
            'revision': int(row['revision'] or 0),
            'updatedAt': float(row['updated_at'] or 0),
            'device': row['device'] or '',
            'platform': row['platform'] or '',
            'storedAt': float(row['stored_at'] or 0),
            'payload': payload if isinstance(payload, dict) else None,
        }

    def push_progress(self, user_id, payload, updated_at=None, device='', platform='', force=False):
        if not isinstance(payload, dict):
            raise AccountError('payload 需为 JSON 对象', 'invalid_payload', 400)
        payload = dict(payload)
        try:
            incoming_ts = float(updated_at if updated_at is not None else payload.get('updatedAt') or _now())
        except Exception:
            incoming_ts = _now()
        # 客户端可能传毫秒；统一转为秒级时间戳
        if incoming_ts > 1e12:
            incoming_ts = incoming_ts / 1000.0
        payload['updatedAt'] = incoming_ts
        device = str(device or payload.get('device') or '')[:120]
        platform = str(platform or payload.get('platform') or '')[:40]
        encoded = json.dumps(payload, ensure_ascii=False, separators=(',', ':'))
        now = _now()
        with self.lock:
            row = self.conn.execute('SELECT * FROM progress WHERE user_id = ?', (user_id,)).fetchone()
            if row is not None and not force:
                server_ts = float(row['updated_at'] or 0)
                if incoming_ts + 1e-6 < server_ts:
                    return {
                        'accepted': False,
                        'revision': int(row['revision'] or 0),
                        'updatedAt': server_ts,
                        'device': row['device'] or '',
                        'platform': row['platform'] or '',
                    }
                revision = int(row['revision'] or 0) + 1
                self.conn.execute(
                    'UPDATE progress SET payload_json=?, revision=?, updated_at=?, device=?, platform=?, stored_at=? WHERE user_id=?',
                    (encoded, revision, incoming_ts, device, platform, now, user_id))
            elif row is not None:
                revision = int(row['revision'] or 0) + 1
                self.conn.execute(
                    'UPDATE progress SET payload_json=?, revision=?, updated_at=?, device=?, platform=?, stored_at=? WHERE user_id=?',
                    (encoded, revision, incoming_ts, device, platform, now, user_id))
            else:
                revision = 1
                self.conn.execute(
                    'INSERT INTO progress(user_id,payload_json,revision,updated_at,device,platform,stored_at) VALUES(?,?,?,?,?,?,?)',
                    (user_id, encoded, revision, incoming_ts, device, platform, now))
            self.conn.commit()
        return {
            'accepted': True,
            'revision': revision,
            'updatedAt': incoming_ts,
            'device': device,
            'platform': platform,
        }

    def user_count(self):
        with self.lock:
            row = self.conn.execute('SELECT COUNT(*) AS n FROM users').fetchone()
            return int(row['n'] if row else 0)

    def list_sessions(self, user_id, current_token=''):
        now = _now()
        current_hash = _hash_token(str(current_token)) if current_token else ''
        with self.lock:
            self.conn.execute('DELETE FROM sessions WHERE expires_at <= ?', (now,))
            rows = self.conn.execute(
                'SELECT token_hash, platform, device, created_at, last_seen_at, expires_at '
                'FROM sessions WHERE user_id = ? ORDER BY last_seen_at DESC',
                (user_id,)
            ).fetchall()
            self.conn.commit()
        items = []
        for r in rows:
            th = str(r['token_hash'] or '')
            items.append({
                'id': th[:16],
                'platform': r['platform'] or '',
                'device': r['device'] or '',
                'createdAt': float(r['created_at'] or 0),
                'lastSeenAt': float(r['last_seen_at'] or 0),
                'expiresAt': float(r['expires_at'] or 0),
                'current': bool(current_hash and hmac.compare_digest(th, current_hash)),
            })
        return items

    def revoke_session(self, user_id, session_id=None, current_token='', others_only=False):
        with self.lock:
            if others_only:
                if not current_token:
                    raise AccountError('缺少当前会话令牌', 'bad_request', 400)
                cur_hash = _hash_token(str(current_token))
                cur = self.conn.execute(
                    'DELETE FROM sessions WHERE user_id = ? AND token_hash != ?',
                    (user_id, cur_hash)
                )
                self.conn.commit()
                return int(cur.rowcount)
            sid = str(session_id or '').strip().lower()
            if len(sid) < 8 or not re.match(r'^[0-9a-f]+$', sid):
                raise AccountError('无效的会话标识', 'invalid_session_id', 400)
            rows = self.conn.execute(
                'SELECT token_hash FROM sessions WHERE user_id = ?',
                (user_id,)
            ).fetchall()
            matched = [r['token_hash'] for r in rows if str(r['token_hash']).startswith(sid)]
            if not matched:
                return 0
            for th in matched:
                self.conn.execute('DELETE FROM sessions WHERE user_id = ? AND token_hash = ?', (user_id, th))
            self.conn.commit()
            return len(matched)

    def rotate_cloud_token(self, user_id):
        new_token = secrets.token_urlsafe(32)
        now = _now()
        with self.lock:
            cur = self.conn.execute(
                'UPDATE users SET cloud_token = ?, updated_at = ? WHERE id = ?',
                (new_token, now, user_id)
            )
            self.conn.commit()
            if cur.rowcount == 0:
                raise AccountError('账号不存在', 'not_found', 404)
        return new_token

    def close(self):
        with self.lock:
            try:
                self.conn.close()
            except Exception:
                pass
