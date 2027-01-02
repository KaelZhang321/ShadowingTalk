#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""账号 / 学习进度同步 HTTP 路由处理器，供 server/app.py（云端与主仓库版本）复用。"""
from account_store import AccountError


def _bearer(handler):
    auth = handler.headers.get('Authorization') or ''
    if auth.lower().startswith('bearer '):
        return auth[7:].strip()
    return ''


def _send_err(handler, err):
    handler._send(err.status, {'ok': False, 'error': err.code, 'code': err.code, 'detail': err.message})


def _auth_user(handler, store):
    token = _bearer(handler)
    user = store.authenticate(token) if token else None
    if user is None:
        handler._send(401, {'ok': False, 'error': 'unauthorized', 'code': 'unauthorized', 'detail': '登录已失效，请重新登录'})
        return None, token
    return user, token


def _is_direct_loopback(handler):
    host = (handler.client_address[0] if getattr(handler, 'client_address', None) else '') or ''
    if host not in ('127.0.0.1', '::1'):
        return False
    if handler.headers.get('X-Forwarded-For') or handler.headers.get('X-Real-IP'):
        return False
    return True


def handle_get(handler, path, query, store):
    """处理 GET /api/auth/me、/api/auth/verify-cloud-token 与 GET /api/sync/progress。返回 HTTP code。"""
    if path == '/api/auth/verify-cloud-token':
        if not _is_direct_loopback(handler):
            handler._send(403, {'ok': False, 'error': 'forbidden', 'detail': 'internal only'})
            return 403
        token = _bearer(handler)
        user = store.verify_cloud_token(token) if token else None
        if user is None:
            handler._send(401, {'ok': False, 'error': 'unauthorized', 'detail': 'invalid cloud token'})
            return 401
        handler._send(200, {'ok': True, 'user': user})
        return 200
    if path == '/api/auth/me':
        user, _ = _auth_user(handler, store)
        if user is None:
            return 401
        handler._send(200, {'ok': True, 'user': user, 'cloudToken': store.get_cloud_token(user['id'])})
        return 200
    if path == '/api/auth/sessions':
        user, token = _auth_user(handler, store)
        if user is None:
            return 401
        handler._send(200, {'ok': True, 'items': store.list_sessions(user['id'], current_token=token)})
        return 200
    if path == '/api/sync/progress':
        user, _ = _auth_user(handler, store)
        if user is None:
            return 401
        data = store.get_progress(user['id'])
        handler._send(200, {'ok': True, **data})
        return 200
    handler._send(404, {'ok': False, 'error': 'not_found', 'detail': '未知账号接口'})
    return 404


def handle_post(handler, path, store):
    """处理 /api/auth/register|login|logout 与 POST /api/sync/progress。返回 HTTP code。"""
    try:
        if path == '/api/auth/register':
            body = handler._read_json(limit=16384)
            if not isinstance(body, dict):
                raise AccountError('请求体需为 JSON 对象', 'bad_request', 400)
            res = store.register(
                body.get('email'), body.get('password'), username=body.get('username') or '',
                platform=str(body.get('platform') or 'mac'), device=str(body.get('device') or ''))
            handler._send(200, {'ok': True, **res})
            return 200
        if path == '/api/auth/login':
            body = handler._read_json(limit=16384)
            if not isinstance(body, dict):
                raise AccountError('请求体需为 JSON 对象', 'bad_request', 400)
            res = store.login(
                body.get('email'), body.get('password'),
                platform=str(body.get('platform') or 'mac'), device=str(body.get('device') or ''))
            handler._send(200, {'ok': True, **res})
            return 200
        if path == '/api/auth/logout':
            token = _bearer(handler)
            if token:
                store.logout(token)
            handler._send(200, {'ok': True})
            return 200
        if path == '/api/auth/sessions/revoke':
            user, token = _auth_user(handler, store)
            if user is None:
                return 401
            body = handler._read_json(limit=8192)
            if not isinstance(body, dict):
                raise AccountError('请求体需为 JSON 对象', 'bad_request', 400)
            revoked = store.revoke_session(
                user['id'],
                session_id=body.get('sessionId'),
                current_token=token,
                others_only=bool(body.get('othersOnly'))
            )
            handler._send(200, {
                'ok': True,
                'revoked': revoked,
                'items': store.list_sessions(user['id'], current_token=token)
            })
            return 200
        if path == '/api/auth/rotate-cloud-token':
            user, _ = _auth_user(handler, store)
            if user is None:
                return 401
            new_cloud_token = store.rotate_cloud_token(user['id'])
            handler._send(200, {'ok': True, 'cloudToken': new_cloud_token})
            return 200
        if path == '/api/sync/progress':
            user, _ = _auth_user(handler, store)
            if user is None:
                return 401
            body = handler._read_json(limit=8_000_000)
            if not isinstance(body, dict):
                raise AccountError('请求体需为 JSON 对象（上限 8MB）', 'bad_request', 400)
            payload = body.get('payload')
            if not isinstance(payload, dict):
                raise AccountError('payload 需为 JSON 对象', 'invalid_payload', 400)
            res = store.push_progress(
                user['id'], payload,
                updated_at=body.get('updatedAt'),
                device=str(body.get('device') or ''), platform=str(body.get('platform') or ''),
                force=bool(body.get('force')))
            handler._send(200, {'ok': True, **res})
            return 200
        handler._send(404, {'ok': False, 'error': 'not_found', 'detail': '未知账号接口'})
        return 404
    except AccountError as e:
        _send_err(handler, e)
        return e.status
