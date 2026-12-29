#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""跨端 SRS（FSRS-6）同步存储：Mac 与 TV 通过最后写入胜出（updatedAt）合并卡片。

数学规范与 mac/Sources/ShadowCore/FSRS6.swift 保持一致（官方默认 21 参数，关闭随机模糊）。
不保存任何密钥，仅保存用户收藏/复习词条与排程状态。
"""
import json
import math
import os
import threading
import time

W_DEFAULT = [
    0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796,
    1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542,
]
S_MIN = 0.001
RETENTION = 0.9


def today_day():
    # 本地日序号（与 Swift Dates.today() 的 epochDay 对齐：UTC 1970-01-01 起的天数按本地时区偏移计算）
    t = time.localtime()
    import calendar
    return calendar.timegm((t.tm_year, t.tm_mon, t.tm_mday, 0, 0, 0, 0, 0, 0)) // 86400


def _clamp_s(s):
    try:
        v = float(s)
    except Exception:
        return S_MIN
    if not math.isfinite(v):
        return S_MIN
    return max(S_MIN, v)


def _clamp_d(d):
    return min(10.0, max(1.0, float(d)))


class FSRS6:
    def __init__(self, w=None):
        self.w = w if (w and len(w) == 21) else W_DEFAULT
        self.decay = -self.w[20]
        self.factor = pow(0.9, 1.0 / self.decay) - 1.0

    def init_s(self, rating):
        return _clamp_s(self.w[max(0, min(2, int(rating) - 1))])

    def init_d(self, rating, clamp=True):
        d = self.w[4] - math.exp(self.w[5] * (int(rating) - 1)) + 1.0
        return _clamp_d(d) if clamp else d

    def r(self, elapsed_days, s):
        return pow(1.0 + self.factor * max(0.0, elapsed_days) / max(S_MIN, s), self.decay)

    def interval_days(self, s):
        days = (_clamp_s(s) / self.factor) * (pow(RETENTION, 1.0 / self.decay) - 1.0)
        return min(36500, max(1, int(round(days))))

    def short_term_s(self, s, rating):
        inc = math.exp(self.w[17] * (int(rating) - 3.0 + self.w[18])) * pow(_clamp_s(s), -self.w[19])
        eff = inc if int(rating) == 1 else max(1.0, inc)
        return _clamp_s(s * eff)

    def next_d(self, d, rating):
        delta = -self.w[6] * (int(rating) - 3)
        damped = d + (10.0 - d) * delta / 9.0
        mean_rev = self.w[7] * self.init_d(3, clamp=False) + (1.0 - self.w[7]) * damped
        return _clamp_d(mean_rev)

    def review(self, card, rating, now_ts=None, day=None):
        rating = int(rating)
        if rating not in (1, 2, 3):
            raise ValueError('rating 必须为 1(不认识)/2(模糊)/3(认识)')
        now_ts = time.time() if now_ts is None else now_ts
        day = today_day() if day is None else int(day)
        c = dict(card or {})
        s = _clamp_s(c.get('stability') or 0)
        d = _clamp_d(c.get('difficulty') or 5)
        last = int(c.get('lastReviewDay') or 0)
        reps = int(c.get('reps') or 0)
        lapses = int(c.get('lapses') or 0)
        elapsed = max(0, day - last) if (reps > 0 and last > 0) else 0
        if s <= 0 or reps == 0:
            new_s = self.init_s(rating)
            new_d = self.init_d(rating)
        else:
            r_now = self.r(elapsed, s)
            if elapsed < 1:
                new_s = self.short_term_s(s, rating)
            elif rating == 1:
                # 遗忘：忘记后稳定度公式（与 py-fsrs FSRS-6 一致）
                new_s_fail = (
                    self.w[11] * pow(d, -self.w[12]) * (pow(s + 1, self.w[13]) - 1)
                    * math.exp(self.w[14] * (1 - r_now))
                )
                new_s = _clamp_s(min(s, new_s_fail))
                lapses += 1
            else:
                hard_pen = self.w[15] if rating == 2 else 1.0
                easy_bonus = self.w[16] if rating == 3 else 1.0
                inc = 1.0 + math.exp(self.w[8]) * (11.0 - d) * pow(s, -self.w[9]) * (
                    math.exp((1.0 - r_now) * self.w[10]) - 1.0
                ) * hard_pen * easy_bonus
                new_s = _clamp_s(s * inc)
            new_d = self.next_d(d, rating)
        new_s = min(36500.0, max(S_MIN, new_s))
        if rating in (1, 2):
            # 与 Mac SrsDeck.grade 对齐：不认识/模糊未学会，dueDay 保持今天（当轮由客户端隔 3/8 张插回）
            due = day
        else:
            due = day + self.interval_days(new_s)
        c['stability'] = round(new_s, 6)
        c['difficulty'] = round(new_d, 6)
        c['dueDay'] = int(due)
        c['reps'] = reps + 1
        c['lapses'] = lapses
        c['lastReviewDay'] = day
        c['updatedAt'] = now_ts
        return c


class SrsStore:
    def __init__(self, path, device_name='server'):
        self.path = path
        self.device_name = device_name
        self.lock = threading.Lock()
        self.items = {}
        self.engine = FSRS6()
        self._load()

    def _load(self):
        try:
            with open(self.path, 'r', encoding='utf-8') as f:
                obj = json.load(f)
            items = obj.get('items') if isinstance(obj, dict) else None
            if isinstance(items, dict):
                self.items = {str(k): v for k, v in items.items() if isinstance(v, dict) and v.get('id')}
        except Exception:
            self.items = {}

    def _save_locked(self):
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        tmp = self.path + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            json.dump({'version': 1, 'updatedAt': time.time(), 'items': self.items},
                      f, ensure_ascii=False, separators=(',', ':'))
        os.replace(tmp, self.path)

    def all_cards(self):
        with self.lock:
            return list(self.items.values())

    def merge(self, cards, remove_ids=None):
        changed = 0
        with self.lock:
            for c in (cards or []):
                if not isinstance(c, dict):
                    continue
                cid = str(c.get('id') or '').strip()
                front = str(c.get('front') or '').strip()
                if not cid or not front or len(front) > 500:
                    continue
                c = dict(c)
                c['id'] = cid[:160]
                old = self.items.get(cid)
                if old is None or float(c.get('updatedAt') or 0) >= float(old.get('updatedAt') or 0):
                    self.items[cid] = c
                    changed += 1
            for rid in (remove_ids or [])[:500]:
                rid = str(rid)
                if rid in self.items:
                    # 墓碑：用空 front 标记删除，同步给对端清理
                    tomb = dict(self.items[rid])
                    tomb['front'] = ''
                    tomb['deleted'] = True
                    tomb['updatedAt'] = time.time()
                    self.items[rid] = tomb
                    changed += 1
            # 清理超 1 年的墓碑与超量上限（5 万条保护）
            now = time.time()
            dead = [k for k, v in self.items.items()
                    if v.get('deleted') and now - float(v.get('updatedAt') or 0) > 365 * 86400]
            for k in dead:
                self.items.pop(k, None)
            if len(self.items) > 50000:
                ordered = sorted(self.items.items(), key=lambda kv: float(kv[1].get('updatedAt') or 0), reverse=True)
                self.items = dict(ordered[:50000])
            if changed:
                self._save_locked()
            out = [v for v in self.items.values() if not v.get('deleted')]
        return out

    def rate(self, card_id, rating, template=None, origin='tv'):
        now = time.time()
        with self.lock:
            cur = self.items.get(card_id)
            if cur is None:
                if not template or not template.get('front'):
                    return None
                cur = dict(template)
                cur['id'] = card_id
            updated = self.engine.review(cur, rating, now_ts=now)
            updated['originDevice'] = origin
            updated['front'] = cur.get('front') or ''
            self.items[card_id] = updated
            self._save_locked()
            return updated
