#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""字幕清洗、局部窗口词级对齐与整句切分（v1.6.0 核心重写）。

针对旧版三大根因修复：
1. 说话人标签（如 `JEFF POSNICK:`）先剥离再对齐，避免 `JEFF` 匹配到 3.8s 后的 `I'm Jeff` 导致锚点漂移；
2. 词级对齐严格限制在「当前字幕 cue 局部时间窗」内，单调推进 ASR 游标，绝不跨段跳配；
3. 短句（Yeah. / Thank you.）绝不丢弃，句子结束时间受「下一句话首词起点」与「本句尾词估算时长」双重硬约束。
"""
import json
import math
import re


SPEAKER_LABEL_RE = re.compile(r"^\s*(?:>>+\s*)?(?:[A-Z][A-Z0-9 .&'’\-]{0,30}|Speaker\s+\d+)\s*:\s+")
ARROW_PREFIX_RE = re.compile(r"^\s*>>+\s*")


def normalize_caption_text(raw, F):
    """清洗单条字幕文本；返回 (clean_text, speaker_change_flag)。保留弯引号转直引号，剔除说话人前缀。"""
    if not raw:
        return '', False
    t = str(raw)
    had_arrow = bool(ARROW_PREFIX_RE.match(t))
    t = (t.replace('’', "'").replace('‘', "'")
          .replace('“', '"').replace('”', '"')
          .replace('–', '-').replace('—', ' '))
    # TED 字幕组片尾署名整行剔除
    if re.search(r"(?i)\b(transcriber|reviewer|proofreader|subtitles?\s+by|translated\s+by)\b\s*:", t):
        return '', False
    t = SPEAKER_LABEL_RE.sub('', t)
    t = ARROW_PREFIX_RE.sub('', t)
    t = F.clean_text(t)
    t = re.sub(r'\s+([.,!?;:])', r'\1', t)
    t = re.sub(r'\s+', ' ', t).strip()
    return t, had_arrow


def read_json3_human(path, F):
    """读取 json3 为离散 cue 列表，自动识别并折叠「滚动窗口自动字幕」。"""
    d = json.load(open(path, 'r', encoding='utf-8'))
    raw_events = []
    for e in d.get('events') or []:
        segs = e.get('segs') or []
        if not segs:
            continue
        txt = ''.join(s.get('utf8', '') for s in segs)
        if not txt.strip():
            continue
        t0 = int(e.get('tStartMs') or 0)
        dur = int(e.get('dDurationMs') or 0)
        # 若所有非换行 seg 都没有 tOffsetMs 且相邻 cue 大量重叠 → 人工离散轨概率高
        offsets = [s.get('tOffsetMs') for s in segs if (s.get('utf8') or '').strip()]
        raw_events.append((t0, dur, txt, offsets, e.get('aAppend')))
    return build_cues_from_raw(raw_events, F)


def build_cues_from_raw(raw_events, F):
    """raw_events: [(start_ms, dur_ms, text, offsets_or_None, aAppend)] -> 清洗后的 cue 列表（不重叠）。"""
    cleaned = []
    for item in raw_events:
        t0, dur, txt = item[0], item[1], item[2]
        a_append = item[4] if len(item) > 4 else None
        clean, arrow = normalize_caption_text(txt, F)
        if not clean or not F.normalize_word(clean):
            continue
        dur = max(300, int(dur or 0))
        cleaned.append({'start': int(t0), 'end': int(t0) + dur, 'dur': dur,
                        'text': clean, 'arrow': arrow, 'aAppend': a_append})
    if not cleaned:
        return []
    cleaned.sort(key=lambda x: (x['start'], -x['end']))

    # 检测滚动字幕：大量相邻事件 start 间距 < dur 且文本尾部与下一事件头部重合
    overlap_votes = 0
    sample_n = min(40, len(cleaned) - 1)
    for i in range(sample_n):
        a, b = cleaned[i], cleaned[i + 1]
        wa = [F.normalize_word(w) for w in a['text'].split() if F.normalize_word(w)]
        wb = [F.normalize_word(w) for w in b['text'].split() if F.normalize_word(w)]
        shared = len(set(wa[-5:]) & set(wb[:5])) if wa and wb else 0
        if b['start'] < a['end'] - 200 and shared >= 1:
            overlap_votes += 1
    is_rolling = sample_n >= 4 and overlap_votes >= max(2, sample_n // 3)

    cues = []
    if is_rolling:
        # 滚动两行字幕：只取每条新增的首行（去重后拼接成离散 cue 流）
        seen_tail = []
        last_end = -1
        for c in cleaned:
            words = c['text'].split()
            if seen_tail and len(words) > 1:
                tail = [F.normalize_word(w) for w in seen_tail[-4:]]
                prefix = [F.normalize_word(w) for w in words[:4]]
                drop = 0
                for k in range(min(len(tail), len(prefix)), 0, -1):
                    if tail[-k:] == prefix[:k]:
                        drop = k
                        break
                if drop:
                    words = words[drop:]
            txt = ' '.join(words).strip()
            if not txt:
                continue
            st = max(c['start'], last_end)
            if c['end'] <= st + 120:
                continue
            cue = dict(c, start=st, text=txt, end=min(c['end'], st + 3600))
            cue['dur'] = cue['end'] - cue['start']
            cues.append(cue)
            last_end = cue['end']
            seen_tail = c['text'].split()
    else:
        prev_end = 0
        for c in cleaned:
            st = max(int(c['start']), prev_end)
            en = max(st + 300, int(c['end']))
            # 若下一条紧跟着，不把 dur 人为拉长；保留原始 end
            cue = dict(c, start=st, end=en, dur=en - st)
            cues.append(cue)
            prev_end = en
    return cues


def cues_from_snippets(snippets, F):
    """youtube-transcript-api / 普通 [{start,duration,text}]（秒或毫秒）转 cue。"""
    raw = []
    for s in snippets:
        if isinstance(s, dict):
            st, du, tx = s.get('start', 0), s.get('duration', 0), s.get('text', '')
        else:
            st, du, tx = s.start, s.duration, s.text
        st_f, du_f = float(st or 0), float(du or 0)
        t0 = int(round(st_f * 1000)) if st_f < 100000 else int(round(st_f))
        dms = int(round(du_f * 1000)) if du_f < 1000 else int(round(du_f))
        raw.append((t0, dms, tx, None, None))
    return build_cues_from_raw(raw, F)


def asr_words_from_json3(path, F):
    """从 ASR json3 提取带精确 tOffsetMs 的词流，剔除换行符与无时间偏移的碎片。"""
    d = json.load(open(path, 'r', encoding='utf-8'))
    return asr_words_from_json3_dict(d, F)


def asr_words_from_json3_dict(d, F):
    out = []
    for e in d.get('events') or []:
        segs = e.get('segs') or []
        base = int(e.get('tStartMs') or 0)
        for idx, s in enumerate(segs):
            raw = (s.get('utf8') or '')
            if not raw.strip() or raw.startswith('[') or raw.startswith('('):
                continue
            off = s.get('tOffsetMs')
            if off is None and idx > 0:
                continue
            t = base + int(off or 0)
            for piece in raw.split():
                clean = F.clean_text(piece)
                norm = F.normalize_word(clean)
                if not norm or len(norm) < 1:
                    continue
                if not re.search(r'[a-zA-Z]', norm):
                    continue
                if out and out[-1]['norm'] == norm and abs(out[-1]['t'] - t) < 60:
                    continue
                out.append({'w': clean, 'norm': norm, 't': t})
    out.sort(key=lambda x: x['t'])
    return attach_asr_ends(out)


def attach_asr_ends(words):
    out = []
    for i, w in enumerate(words):
        t = int(w['t'])
        nxt_t = int(words[i + 1]['t']) if i + 1 < len(words) else t + 260
        norm = w.get('norm') or re.sub(r'[^a-z0-9]', '', str(w.get('w') or '').lower())
        est = max(110, min(650, len(norm) * 78))
        end = min(nxt_t, t + est) if nxt_t > t else t + est
        end = max(t + 80, end)
        d = dict(w)
        d['t'] = t
        d['end'] = end
        d['norm'] = norm
        out.append(d)
    return out


def _token_sim(cue_norm, asr_norm):
    if not cue_norm or not asr_norm:
        return 0.0
    if cue_norm == asr_norm:
        return 2.4
    # 数字与英文数字等价（简单处理）
    if len(cue_norm) >= 3 and cue_norm == asr_norm + 's':
        return 2.0
    if len(asr_norm) >= 3 and asr_norm == cue_norm + 's':
        return 2.0
    if len(cue_norm) >= 4 and len(asr_norm) >= 4:
        # 允许一次插入/删除/替换（编辑距离 <= 1）
        if abs(len(cue_norm) - len(asr_norm)) <= 1:
            a, b = cue_norm, asr_norm
            if len(a) > len(b):
                a, b = b, a
            i = j = diff = 0
            while i < len(a) and j < len(b):
                if a[i] == b[j]:
                    i += 1; j += 1
                else:
                    diff += 1
                    if diff > 1:
                        break
                    if len(a) == len(b):
                        i += 1; j += 1
                    else:
                        j += 1
            diff += (len(a) - i) + (len(b) - j)
            if diff <= 1:
                return 1.9
        if len(asr_norm) >= 5 and (asr_norm.startswith(cue_norm[:4]) or cue_norm.startswith(asr_norm[:4])):
            return 1.6
    return 0.0


def align_cue_words(cue_words, cue_start, cue_end, next_cue_start, asr_words, cursor):
    """在 [cue_start-450, min(cue_end+650, next_cue_start+300)] 局部窗口内单调匹配 cue 词序列。
    返回 (times_abs_ms_list, new_cursor)。找不到锚点的词严格在 cue 时间窗内插值，绝不跨 cue 跳配。
    """
    n = len(cue_words)
    lo = max(0, cue_start - 450)
    hi = cue_end + 650
    if next_cue_start is not None:
        hi = min(hi, max(lo + 500, next_cue_start + 300))
    hi = max(lo + 500, hi)

    # 候选 ASR 起点（单调游标允许最多回看 2 个词，但不得早于 lo）
    start_idx = cursor
    while start_idx > 0 and asr_words[start_idx - 1]['t'] >= lo - 120 and cursor - start_idx < 2:
        start_idx -= 1
    cand = []
    k = start_idx
    while k < len(asr_words) and asr_words[k]['t'] <= hi and len(cand) < max(40, n * 4 + 16):
        cand.append((k, asr_words[k]))
        k += 1

    # 局部 Needleman-Wunsch 单调对齐（n <= 60，候选 <= 240，矩阵很小）
    m = len(cand)
    gap_cue = -1.5     # cue 中未被 ASR 识别的词
    gap_asr = -0.35    # ASR 中多出的语气词（uh/um）或说话人插话
    NEG = -1e9
    dp = [[NEG] * (m + 1) for _ in range(n + 1)]
    bt = [[None] * (m + 1) for _ in range(n + 1)]
    dp[0][0] = 0.0
    for j in range(1, m + 1):
        dp[0][j] = dp[0][j - 1] + gap_asr
        bt[0][j] = 'up'
    for i in range(1, n + 1):
        dp[i][0] = dp[i - 1][0] + gap_cue
        bt[i][0] = 'left'
    span_ms = max(600.0, float(cue_end - cue_start))
    for i in range(1, n + 1):
        exp_ratio = (i - 0.5) / max(1, n)
        exp_t = cue_start + span_ms * exp_ratio
        for j in range(1, m + 1):
            aw = cand[j - 1][1]
            sim = _token_sim(cue_words[i - 1], aw['norm'])
            best_v = dp[i - 1][j - 1] + sim - abs(aw['t'] - exp_t) / 18000.0 if sim > 0 else NEG
            best_t = 'diag' if sim > 0 else None
            v_up = dp[i][j - 1] + gap_asr
            if v_up > best_v:
                best_v, best_t = v_up, 'up'
            v_left = dp[i - 1][j] + gap_cue
            if v_left > best_v:
                best_v, best_t = v_left, 'left'
            dp[i][j] = best_v
            bt[i][j] = best_t

    matched = {}
    i, j = n, m
    new_cursor = cursor
    while i > 0 or j > 0:
        t = bt[i][j]
        if t == 'diag':
            matched[i - 1] = cand[j - 1][1]['t']
            new_cursor = max(new_cursor, cand[j - 1][0] + 1)
            i -= 1; j -= 1
        elif t == 'up':
            j -= 1
        elif t == 'left':
            i -= 1
        else:
            break

    # 在 cue 窗口内填充所有词的绝对起点（锚点之间按词权重线性插值，未锚定部分限制在 cue 边界内）
    floor_t = max(lo, cue_start - 160)
    ceil_t = min(hi, (next_cue_start - 60) if next_cue_start else (cue_end + 350))
    ceil_t = max(floor_t + n * 50, ceil_t)

    times = [None] * n
    for idx, t in matched.items():
        times[idx] = max(floor_t, min(ceil_t, float(t)))

    weights = [max(2.0, float(len(re.sub(r'[^A-Za-z]', '', w)) or 2)) for w in cue_words]
    anchor_pts = [(-1, floor_t - weights[0] * 50.0)] + sorted(
        (idx, float(t)) for idx, t in enumerate(times) if t is not None
    ) + [(n, ceil_t + weights[-1] * 50.0)]
    for (i0, t0), (i1, t1) in zip(anchor_pts, anchor_pts[1:]):
        span_i = i1 - i0
        if span_i <= 1:
            continue
        t1 = max(t0 + span_i * 45.0, t1)
        for r in range(1, span_i):
            frac = r / float(span_i)
            times[i0 + r] = t0 + (t1 - t0) * frac

    # 严格单调、且落在局部窗口内
    clean_times = []
    prev = floor_t - 50.0
    for idx in range(n):
        v = times[idx] if times[idx] is not None else floor_t
        v = max(prev + 40.0, min(ceil_t, float(v)))
        prev = v
        clean_times.append(int(round(v)))
    # 若末端顶到 ceil_t 造成积压，向前回退保证最后词也不超过 ceil_t
    for idx in range(n - 2, -1, -1):
        if clean_times[idx] >= clean_times[idx + 1] - 35:
            clean_times[idx] = max(int(floor_t), clean_times[idx + 1] - max(40, int(weights[idx] * 35)))
    return clean_times, new_cursor


def _est_word_end(toks, i):
    t = toks[i]['t']
    if i + 1 < len(toks):
        nt = toks[i + 1]['t']
        if nt - t >= 90:
            return min(nt, t + max(130, min(700, len(toks[i]['norm']) * 85)))
    return t + max(160, min(650, len(toks[i]['norm']) * 85))


def segment_tokens(toks, F):
    """对带绝对时间的词流做整句切分：句末标点优先，长句按停顿/逗号 DP 切分，绝不丢词。"""
    n = len(toks)
    if n == 0:
        return []
    # 无标点比例高（自动字幕/ASR）时开启停顿句界
    punct_cnt = sum(1 for t in toks if F.sentence_end_kind(t['w']) == 'sentence')
    punct_ratio = punct_cnt / max(1, n / 10.0)
    weak_ok = punct_ratio < 0.35

    # 先按强句界切成块（句末标点或说话人切换）
    blocks = []
    cur = [0]
    for i in range(n):
        if i == n - 1:
            cur.append(n)
            blocks.append((cur[0], n))
            break
        kind = F.sentence_end_kind(toks[i]['w'])
        is_end = kind == 'sentence'
        # `>>` 说话人切换标记（前面已清洗，若 arrow 标记在此句首且当前块非空）
        if i + 1 < n and toks[i + 1].get('speakerStart') and i + 1 - cur[0] >= 2:
            is_end = True
        if is_end:
            blocks.append((cur[0], i + 1))
            cur = [i + 1]
    if cur and cur[0] < n:
        blocks.append((cur[0], n))

    # 每块若超长（>28 词或 >13s）用 DP 在停顿/标点处细分；过短碎片合并（不丢句）
    pieces = []
    MAX_W, MAX_MS = 28, 13000
    for a, b in blocks:
        span = _est_word_end(toks, b - 1) - toks[a]['t']
        if b - a <= MAX_W and span <= MAX_MS:
            pieces.append((a, b))
            continue
        # 块内 DP：优先逗号分号/长停顿，词数控制在 6~26
        m = b - a
        INF = 1e18
        dp = [INF] * (m + 1)
        nxt = [0] * (m + 1)
        dp[m] = 0.0
        for ii in range(m - 1, -1, -1):
            for jj in range(ii + 3, min(m, ii + MAX_W) + 1):
                gi, gj = a + ii, a + jj - 1
                dur = _est_word_end(toks, gj) - toks[gi]['t']
                if dur > MAX_MS and jj - ii > 4:
                    break
                w_last = toks[gj]['w']
                kind = F.sentence_end_kind(w_last)
                gap_after = (toks[gj + 1]['t'] - toks[gj]['t']) if gj + 1 < n else 999
                if kind == 'sentence':
                    cost = -8.0
                elif w_last.endswith((',', ';', ':')):
                    cost = -1.0 - (2.5 if gap_after >= 450 else 0.0)
                elif gap_after >= 700:
                    cost = -1.5
                else:
                    cost = 8.0
                cost += abs((jj - ii) - 14) * 0.15
                v = cost + dp[jj]
                if v < dp[ii]:
                    dp[ii], nxt[ii] = v, jj
        pos = a
        while pos < b:
            end_idx = a + nxt[pos - a] if nxt[pos - a] > pos - a else min(b, pos + MAX_W)
            pieces.append((pos, min(b, end_idx)))
            pos = end_idx

    # 合并超短碎片（<1.15s、<=3 词且 <1.75s、省略号悬空尾巴、连词收尾短尾巴）到相邻块
    dangling = {'and', 'or', 'but', 'so', 'to', 'the', 'a', 'an', 'of', 'in', 'on', 'at', 'for', 'with',
                'by', 'that', 'which', 'who', 'because', 'if', 'when', 'while', 'as', 'than', 'like'}

    def _is_tiny(a, b):
        wc = sum(1 for k in range(a, b) if toks[k]['norm'])
        s = max(0, toks[a]['t'] - 140)
        e = _est_word_end(toks, b - 1) + 180
        dur = max(0, e - s)
        kind_end = F.sentence_end_kind(toks[b - 1]['w'])
        if dur < 900:
            return True
        if kind_end != 'sentence' and (dur < 1650 or (wc <= 5 and dur < 2200)):
            return True
        last_norm = toks[b - 1].get('norm') or ''
        if last_norm in dangling and wc <= 10 and dur < 3800:
            return True
        return False

    work = list(pieces)
    for _ in range(4):
        changed = False
        merged = []
        i = 0
        while i < len(work):
            a, b = work[i]
            if _is_tiny(a, b):
                if merged:
                    pa, pb = merged[-1]
                    comb_wc = sum(1 for k in range(pa, b) if toks[k]['norm'])
                    comb_dur = _est_word_end(toks, b - 1) - toks[pa]['t']
                    if comb_wc <= 32 and comb_dur <= 22000:
                        merged[-1] = (pa, b)
                        changed = True
                        i += 1
                        continue
                if i + 1 < len(work):
                    na, nb = work[i + 1]
                    comb_wc = sum(1 for k in range(a, nb) if toks[k]['norm'])
                    comb_dur = _est_word_end(toks, nb - 1) - toks[a]['t']
                    if comb_wc <= 32 and comb_dur <= 22000:
                        work[i + 1] = (a, nb)
                        changed = True
                        i += 1
                        continue
            merged.append((a, b))
            i += 1
        work = merged
        if not changed:
            break
    return work


def build_sentences(human_events, asr_words=None, F=None):
    """主入口：human_events=[{start,dur,text}]，asr_words=[{w/norm,t,end}] -> 整句列表（含相对词时间）。"""
    if F is None:
        raise ValueError('F (fetch_youtube_corpus module) is required')

    # 若输入是原始 dict 列表则构造 cues；若已是 build_cues_from_raw 结果（带 'dur'/'end' 且 clean）直接用
    raw = []
    for ev in human_events or []:
        raw.append((int(ev['start']), int(ev.get('dur') or 0), ev.get('text') or '', None, ev.get('aAppend')))
    cues = build_cues_from_raw(raw, F)
    if not cues:
        return []

    asr_words = asr_words or []
    toks = []
    cursor = 0
    for ci, cue in enumerate(cues):
        raw_parts = cue['text'].split()
        disp = []
        norms = []
        for w in raw_parts:
            norm = F.normalize_word(w)
            if not norm:
                continue
            disp.append(w)
            norms.append(norm)
        if not disp:
            continue
        next_start = None
        for nc in cues[ci + 1:]:
            next_start = nc['start']
            break
        if asr_words:
            abs_times, cursor = align_cue_words(norms, cue['start'], cue['end'], next_start, asr_words, cursor)
        else:
            span = max(300, min(cue['dur'], (next_start - cue['start'] - 80) if next_start else cue['dur']))
            weights = [max(2, len(n)) for n in norms]
            tot = sum(weights)
            acc = 0
            abs_times = []
            for wt in weights:
                abs_times.append(int(cue['start'] + span * (acc / tot)))
                acc += wt
        for w, norm, t in zip(disp, norms, abs_times):
            toks.append({
                'w': w, 'norm': norm, 't': t, 'cue': ci,
                'cue0': cue['start'], 'cue1': cue['end'],
                'speakerStart': bool(cue.get('arrow')),
            })
    if not toks:
        return []
    # 全局单调保证（相邻词至少间隔 25ms，防止插值压平）
    for i in range(1, len(toks)):
        if toks[i]['t'] < toks[i - 1]['t'] + 25:
            toks[i]['t'] = toks[i - 1]['t'] + 25

    pieces = segment_tokens(toks, F)
    out = []
    prev_end_ms = 0
    for a, b in pieces:
        text = re.sub(r'\s+([.,!?;:])', r'\1', ' '.join(toks[k]['w'] for k in range(a, b))).strip()
        if not text:
            continue
        if text[0].isalpha():
            text = text[0].upper() + text[1:]
        first_t = toks[a]['t']
        last_t = toks[b - 1]['t']
        last_end_est = max(last_t + 120, _est_word_end(toks, b - 1))

        # 句首以 ASR/插值后的首词时间为准，不再被晚出现的 CC 字幕条 cue0 强行推后
        start = max(0, first_t - 170)

        # 尾界：本句最后一个词的结束 + 180ms 尾音，硬约束不越过下一个词起点 - 40ms
        end = last_end_est + 180
        if b < len(toks):
            end = min(end, toks[b]['t'] - 40)
        # 不无限拖入长静音（最多不超过末词估算结束 + 650ms）；绝不因 cue1 早于词发声而截断尾音
        end = min(end, last_end_est + 650)
        min_dur = 750 if (b - a) <= 4 else 1100
        min_end = start + min_dur
        if end < min_end:
            limit = (toks[b]['t'] - 40) if b < len(toks) else (min_end + 400)
            end = min(max(min_end, end), max(start + 550, limit))
        if out and start < out[-1]['endMs']:
            # 与前一句发声窗口重叠时，取两句词间隙中点作为分界，避免把任一句压成 0.x 秒
            prev_w_end = toks[a - 1]['t'] + max(120, min(500, len(toks[a - 1]['norm']) * 75)) if a > 0 else prev_end_ms
            boundary = max(out[-1]['startMs'] + 550, (prev_w_end + first_t) // 2)
            out[-1]['endMs'] = int(boundary)
            out[-1]['durMs'] = int(boundary) - int(out[-1]['startMs'])
            start = max(int(boundary), min(start, int(boundary)))
            if end <= start + 250:
                end = start + 600
        if end <= start + 200:
            end = start + 650

        words = []
        prev_wt = 0
        dur_ms = end - start
        for k in range(a, b):
            rel = max(0, int(round(toks[k]['t'] - start)))
            rel = max(prev_wt, min(dur_ms - 40, rel))
            prev_wt = rel
            words.append({'w': toks[k]['w'], 't': rel})
        sent = {
            'text': text, 'startMs': int(start), 'endMs': int(end), 'durMs': int(end - start),
            'words': words, '_boundary': F.sentence_end_kind(toks[b - 1]['w']),
            'zh': '',
        }
        # Whisper 末尾偶发重复句去重：与前一句文本高度一致且首尾相接时跳过
        if out:
            import difflib
            prev_norm = re.sub(r'[^a-z]', '', out[-1]['text'].lower())
            cur_norm = re.sub(r'[^a-z]', '', sent['text'].lower())
            if prev_norm and cur_norm and prev_norm == cur_norm and start - out[-1]['endMs'] < 500:
                continue
            if prev_norm and len(cur_norm) > 12 and abs(len(cur_norm) - len(prev_norm)) / max(len(prev_norm), 1) < 0.08 \
                    and difflib.SequenceMatcher(None, prev_norm, cur_norm).ratio() > 0.9 and start - out[-1]['endMs'] < 350:
                continue
        out.append(sent)
        prev_end_ms = int(end)
    return out


def assemble_video(F, vid, meta, sentences, max_preview_sections=10000, captions_kind='人工 CC',
                   caption_source='subtitle-pipeline'):
    """把已切分好的句子封装成与 F.build_video 一致的 course dict（保留 zh 字段）。"""
    if not sentences:
        return None
    total_ms = int(meta.get('duration') or 1) * 1000
    sentences = [s for s in sentences if s['startMs'] < total_ms - 500] or sentences
    for s in sentences:
        s['changes'] = F.detect_changes(s.get('words') or [])
        s['chunks'] = F.extract_chunks(s['text'])
        s['zh'] = s.get('zh') or ''

    sections, cur = [], []
    for s in sentences:
        span = (s['endMs'] - cur[0]['startMs']) if cur else 0
        if cur and (len(cur) >= 6 or span >= 45000 or (s['endMs'] - cur[0]['startMs']) > 90000):
            sections.append(cur)
            cur = []
        cur.append(s)
    if cur:
        sections.append(cur)
    if len(sections) >= 2:
        first = sections[0]
        if len(first) < 3 and (first[-1]['endMs'] - first[0]['startMs']) < 12000:
            sections[1] = sections.pop(0) + sections[1]
    while len(sections) >= 2:
        last = sections[-1]
        if (last[-1]['endMs'] - last[0]['startMs']) < 15000 or len(last) < 3:
            tail = sections.pop()
            sections[-1] = sections[-1] + tail
        else:
            break

    sec_out = []
    prev_diff = None
    for idx, sec in enumerate(sections):
        ms = F.wpm_of(sec)
        lv, basis = F.est_level(ms['wpm'], ms['stats']['longPct'], ms['stats']['avgWords'])
        base_hard = (ms['wpm'] >= 160) or (ms['stats']['longPct'] >= 0.22) or (ms['stats']['avgWords'] >= 17)
        diff = ('难' if base_hard else '易') if idx == 0 else ('易' if prev_diff == '难' else '难')
        prev_diff = diff
        sec_out.append({
            'id': f'{vid}-{idx+1:02d}', 'n': idx + 1,
            'startMs': sec[0]['startMs'], 'endMs': sec[-1]['endMs'],
            'startLabel': F.fmt_mmss(sec[0]['startMs']), 'endLabel': F.fmt_mmss(sec[-1]['endMs']),
            'durationSec': round((sec[-1]['endMs'] - sec[0]['startMs']) / 1000.0, 1),
            'sentenceCount': len(sec), 'wpm': ms['wpm'], 'level': lv, 'levelBasis': basis,
            'difficulty': diff, 'hardBase': '难' if base_hard else '易',
            'changes': sorted({c['type'] for x in sec for c in x['changes']}),
            'sentences': [
                {'text': x['text'], 'startMs': x['startMs'], 'endMs': x['endMs'], 'durMs': x['durMs'],
                 'words': x['words'], 'changes': x['changes'], 'chunks': x['chunks'], 'zh': x.get('zh') or ''}
                for x in sec
            ],
        })

    all_wpm = F.wpm_of(sentences)
    level, level_basis = F.est_level(all_wpm['wpm'], all_wpm['stats']['longPct'], all_wpm['stats']['avgWords'])
    chapters = [{'title': ch.get('title') or '', 'startSec': int(ch.get('start_time') or 0),
                 'endSec': int(ch.get('end_time') or 0)} for ch in (meta.get('chapters') or [])]
    title_full = meta.get('title') or vid
    parts = [p.strip() for p in title_full.split('|')]
    short_title = parts[0] if parts else title_full
    channel = meta.get('channel') or meta.get('uploader') or ''
    topics = []
    hay = ' '.join(parts).lower()
    for pat, label in F.TOPIC_RULES:
        if re.search(pat, hay):
            topics.append(label)
    if len(topics) < 2:
        hay2 = hay + ' ' + ' '.join(meta.get('tags') or []).lower()
        for pat, label in F.TOPIC_RULES:
            if label not in topics and re.search(pat, hay2):
                topics.append(label)
    topic = F.VIDEO_TOPIC.get(vid) or F.CHANNEL_TOPIC.get(channel) or (topics[0] if topics else (meta.get('categories') or ['语言学习'])[0])
    if topic not in topics:
        topics = [topic]

    dur_s = int(meta.get('duration') or 1)
    return {
        'id': vid, 'videoId': vid, 'title': short_title[:80], 'titleFull': title_full,
        'speaker': parts[1] if len(parts) > 1 else (meta.get('uploader') or ''),
        'channel': channel,
        'durationSec': dur_s, 'duration': F.fmt_mmss(dur_s * 1000),
        'views': int(meta.get('view_count') or 0), 'viewsLabel': F.human_views(int(meta.get('view_count') or 0)),
        'uploadDate': str(meta.get('upload_date') or ''), 'category': (meta.get('categories') or [''])[0],
        'level': level, 'levelBasis': level_basis, 'wpm': all_wpm['wpm'],
        'longWordPct': round(all_wpm['stats']['longPct'], 2), 'avgWords': round(all_wpm['stats']['avgWords'], 1),
        'topic': topic, 'topics': topics or [topic],
        'thumbnail': meta.get('thumbnail') or f'https://i.ytimg.com/vi/{vid}/mqdefault.jpg',
        'captionsKind': captions_kind, 'captionLang': 'en', 'captionSource': caption_source,
        'totalSentences': len(sentences), 'totalSections': len(sec_out),
        'chapters': chapters,
        'sections': sec_out[:max_preview_sections],
        'restSections': [
            {k: s[k] for k in ('id', 'n', 'startMs', 'endMs', 'startLabel', 'endLabel', 'durationSec', 'sentenceCount', 'wpm', 'level', 'difficulty')}
            for s in sec_out[max_preview_sections:]
        ],
        'stage': '初级' if level in ('A1', 'A2') else '中级' if level == 'B1' else '中高级' if level == 'B2' else '高级',
    }


def flat_sentences(v):
    out = []
    for sec in (v.get('sections') or []):
        for s in (sec.get('sentences') or []):
            out.append(s)
    return out


def _word_squish_ratio(s):
    ts = [w.get('t', 0) for w in (s.get('words') or [])]
    if len(ts) < 6:
        return 0.0
    same = sum(1 for a, b in zip(ts, ts[1:]) if b - a < 12)
    return same / max(1, len(ts) - 1)


def _sentence_is_broken(s):
    dur = int(s.get('endMs', 0)) - int(s.get('startMs', 0))
    wc = len(s.get('words') or []) or len((s.get('text') or '').split())
    if dur <= 0 or abs(int(s.get('durMs') or 0) - dur) > 5:
        return True
    if wc >= 5 and dur < max(950, int(wc * 195)):
        return True
    if _word_squish_ratio(s) >= 0.40:
        return True
    return False


def _natural_speech_ms(s):
    words = s.get('words') or []
    if words:
        est = sum(max(170, min(520, len(w.get('w') or '') * 72 + 45)) for w in words)
        return max(850, min(18000, int(est)))
    txt = s.get('text') or ''
    wc = max(1, len(txt.split()))
    return max(850, min(18000, int(wc * 360)))


def _respace_words(s, F):
    start, end = int(s['startMs']), int(s['endMs'])
    dur = max(300, end - start)
    text_words = (s.get('text') or '').split()
    chars = [max(1, len(re.sub(r'[^A-Za-z0-9]', '', w))) for w in text_words]
    tot = sum(chars) or 1
    acc = 0
    lead = min(130, int(dur * 0.06))
    usable = max(120, dur - lead - 160)
    new_words = []
    for w, c in zip(text_words, chars):
        rel = int(round(lead + usable * (acc / tot)))
        new_words.append({'w': w, 't': max(0, min(dur - 30, rel))})
        acc += c
    s['words'] = new_words
    s['changes'] = F.detect_changes(s['words'])
    s['chunks'] = F.extract_chunks(s['text'])


def polish_course_timings(v, F):
    """离线智能修复课程时间轴（无需重拉字幕）：

    - 把受挤压/扎堆/假 durMs 的连续异常句段，在前后正常句锚点之间的真实时间间隔内按自然发声时长比例分配；
    - 合并 <0.85s 的短碎片与非完整句悬空碎片（完整短感叹句如 Hey, everybody. 保留）；
    - 合并超短首节与超短末节，并保证 durMs == endMs - startMs、句子严格不重叠、词时间单调自然。
    返回 (修复后的课程 dict 原地更新, 修复句数)。
    """
    sec_lists = []
    seen = set()
    for sec in (v.get('sections') or []):
        uniq = [s for s in (sec.get('sentences') or []) if id(s) not in seen]
        seen.update(id(s) for s in uniq)
        sec_lists.append(uniq)
    flat = [s for lst in sec_lists for s in lst]
    if not flat:
        return v, 0
    flat.sort(key=lambda x: int(x.get('startMs') or 0))
    for sec, uniq in zip((v.get('sections') or []), sec_lists):
        sec['sentences'] = [s for s in flat if id(s) in {id(x) for x in uniq}]

    broken_flags = [_sentence_is_broken(s) for s in flat]
    ests = [_natural_speech_ms(s) for s in flat]
    n = len(flat)

    # 1. 逐段修复异常区间：在前后正常句锚点之间的真实间隔内分配（绝不推移后续正常锚点句）
    i = 0
    repaired = 0
    while i < n:
        if not broken_flags[i]:
            i += 1
            continue
        j = i
        while j < n and broken_flags[j]:
            j += 1
        prev_end = int(flat[i - 1]['endMs']) if i > 0 else max(0, int(flat[i]['startMs']) - 200)
        if j < n:
            next_start = int(flat[j]['startMs'])
        else:
            next_start = prev_end + sum(ests[i:j]) + 300
        avail_real = max(0, next_start - prev_end)
        sum_est = sum(ests[i:j]) or 1
        # 自然语速区间（0.72–1.35 倍估算时长）内优先采用真实间隔；绝不把长静音拉满成句子时长
        span_total = min(max(avail_real, int(sum_est * 0.72)), int(sum_est * 1.35))
        cur = prev_end
        acc_est = 0
        for k in range(i, j):
            ns = cur if k == i else max(cur, int(round(prev_end + span_total * (acc_est / sum_est))))
            acc_est += ests[k]
            ne = int(round(prev_end + span_total * (acc_est / sum_est)))
            ne = max(ns + 650, ne)
            ts = [w.get('t', 0) for w in (flat[k].get('words') or [])]
            squish = _word_squish_ratio(flat[k]) >= 0.35
            flat[k]['startMs'] = int(ns)
            flat[k]['endMs'] = int(ne)
            flat[k]['durMs'] = int(ne - ns)
            if squish or len(ts) != len((flat[k].get('text') or '').split()):
                _respace_words(flat[k], F)
            else:
                dur_k = ne - ns
                prev_rel = 0
                for w in flat[k].get('words') or []:
                    rt = max(0, min(dur_k - 30, int(w.get('t', 0))))
                    rt = max(prev_rel, rt)
                    w['t'] = rt
                    prev_rel = rt
            cur = ne
        repaired += (j - i)
        i = j

    # 全局单调与不重叠兜底（绝不动后续句 durMs 与 endMs-startMs 一致性）
    for k in range(1, n):
        if flat[k]['startMs'] < flat[k - 1]['endMs']:
            shift = flat[k - 1]['endMs'] - flat[k]['startMs']
            flat[k]['startMs'] += shift
            flat[k]['endMs'] += shift
            flat[k]['durMs'] = flat[k]['endMs'] - flat[k]['startMs']
            # 若后续是非异常正常句且被轻微推移（仅在前序顺延超真实间隔时发生），保持词相对时间不变
        flat[k]['durMs'] = flat[k]['endMs'] - flat[k]['startMs']

    # 2. 合并超短碎片（仅合并非完整句碎片或 <0.85s 的碎尾；完整短感叹句保留）
    # 按节内合并为主，跨节尾若末节极碎交给后面小节合并处理
    dangling = {'and', 'or', 'but', 'so', 'to', 'the', 'a', 'an', 'of', 'in', 'on', 'at', 'for', 'with',
                'by', 'that', 'which', 'who', 'because', 'if', 'when'}
    for sec in (v.get('sections') or []):
        sents = sec.get('sentences') or []
        out = []
        idx = 0
        while idx < len(sents):
            s = sents[idx]
            dur = int(s['endMs']) - int(s['startMs'])
            last_tok = (s.get('text') or '').split()[-1] if (s.get('text') or '').split() else ''
            kind = F.sentence_end_kind(last_tok)
            last_norm = F.normalize_word(last_tok)
            tiny = (dur < 850) or (kind != 'sentence' and dur < 1400 and len(s.get('text', '').split()) <= 5) \
                or (last_norm in dangling and dur < 2600 and len(s.get('text', '').split()) <= 8)
            if tiny and out:
                prev = out[-1]
                comb_words = sum(len(x.get('text', '').split()) for x in (prev, s))
                if comb_words <= 36 and (s['endMs'] - prev['startMs']) <= 24000:
                    prev['text'] = (prev['text'].rstrip() + ' ' + s['text'].lstrip()).strip()
                    prev['endMs'] = int(max(prev['endMs'], s['endMs']))
                    prev['durMs'] = int(prev['endMs'] - prev['startMs'])
                    zhs = [z for z in (prev.get('zh', '').strip(), (s.get('zh') or '').strip()) if z]
                    prev['zh'] = ' '.join(dict.fromkeys(zhs))
                    # 词列表合并并平移相对时间
                    shifted = [{'w': w['w'], 't': int(w.get('t', 0)) + int(s['startMs']) - int(prev['startMs'])}
                               for w in (s.get('words') or [])]
                    # 若 shifted 起点偏晚/偏早（重排边界后），按比例重排最稳妥
                    prev['words'] = (prev.get('words') or []) + shifted
                    _respace_words(prev, F)
                    prev['changes'] = F.detect_changes(prev['words'])
                    prev['chunks'] = F.extract_chunks(prev['text'])
                    idx += 1
                    continue
            out.append(s)
            idx += 1
        sec['sentences'] = out

    # 3. 合并超短首节与末节，并重算所有小节统计字段
    secs = [s for s in (v.get('sections') or []) if s.get('sentences')]
    if len(secs) >= 2:
        f0 = secs[0]
        if len(f0['sentences']) < 3 and (int(f0['sentences'][-1]['endMs']) - int(f0['sentences'][0]['startMs'])) < 12000:
            secs[1]['sentences'] = f0['sentences'] + secs[1]['sentences']
            secs = secs[1:]
    while len(secs) >= 2:
        last = secs[-1]
        if (int(last['sentences'][-1]['endMs']) - int(last['sentences'][0]['startMs'])) < 15000 or len(last['sentences']) < 3:
            secs[-2]['sentences'] = secs[-2]['sentences'] + last['sentences']
            secs.pop()
        else:
            break

    vid = v.get('id') or 'course'
    prev_diff = None
    sec_clean = []
    for idx, sec in enumerate(secs):
        sents = sec['sentences']
        st = int(sents[0]['startMs'])
        en = max(st + 500, int(sents[-1]['endMs']))
        # 计算本节难度统计
        fake_sent = [{'text': x['text'], 'startMs': x['startMs'], 'endMs': x['endMs'], 'words': x.get('words') or []} for x in sents]
        ms = F.wpm_of(fake_sent)
        lv, basis = F.est_level(ms['wpm'], ms['stats']['longPct'], ms['stats']['avgWords'])
        base_hard = (ms['wpm'] >= 160) or (ms['stats']['longPct'] >= 0.22) or (ms['stats']['avgWords'] >= 17)
        diff = ('难' if base_hard else '易') if idx == 0 else ('易' if prev_diff == '难' else '难')
        prev_diff = diff
        for x in sents:
            x['durMs'] = max(1, int(x['endMs']) - int(x['startMs']))
        sec_clean.append({
            'id': f'{vid}-{idx+1:02d}', 'n': idx + 1,
            'startMs': st, 'endMs': en,
            'startLabel': F.fmt_mmss(st), 'endLabel': F.fmt_mmss(en),
            'durationSec': round((en - st) / 1000.0, 1),
            'sentenceCount': len(sents), 'wpm': ms['wpm'], 'level': lv, 'levelBasis': basis,
            'difficulty': diff, 'hardBase': '难' if base_hard else '易',
            'changes': sorted({c['type'] for x in sents for c in (x.get('changes') or [])}),
            'sentences': sents,
        })
    v['sections'] = sec_clean
    v['restSections'] = []
    v['totalSections'] = len(sec_clean)
    v['totalSentences'] = sum(s['sentenceCount'] for s in sec_clean)
    return v, repaired
