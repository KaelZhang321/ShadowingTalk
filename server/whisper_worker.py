#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""独立子进程入口：在隔离 PYTHONPATH（asr_runtime）下运行 faster-whisper，避免 numpy/ctranslate2 版本污染主引擎。

用法: python3 whisper_worker.py <model_path> <audio_path> [clip_start_sec] [clip_end_sec]
stdout 最后一行输出 JSON：{"ok": true, "segments": [...]}；stderr 输出进度日志。
"""
import json
import os
import sys


def main():
    if len(sys.argv) < 3:
        sys.stderr.write('usage: whisper_worker.py model_path audio_path [start_sec] [end_sec]\n')
        return 2
    model_path, audio_path = sys.argv[1], sys.argv[2]
    start_sec = float(sys.argv[3]) if len(sys.argv) > 3 else 0.0
    end_sec = float(sys.argv[4]) if len(sys.argv) > 4 else 0.0

    os.environ.setdefault('OMP_NUM_THREADS', '4')
    os.environ.setdefault('CT2_VERBOSE', '0')
    from faster_whisper import WhisperModel

    model = WhisperModel(model_path, device='cpu', compute_type='int8', cpu_threads=4)
    kwargs = dict(
        language='en',
        beam_size=5,
        best_of=5,
        vad_filter=True,
        vad_parameters=dict(min_silence_duration_ms=400, speech_pad_ms=120),
        word_timestamps=True,
        condition_on_previous_text=False,
        initial_prompt='Clear English speech, full sentences with punctuation.',
    )
    if end_sec > start_sec > 0 or (start_sec > 0 and end_sec == 0):
        kwargs['clip_timestamps'] = '%g,%g' % (start_sec, end_sec) if end_sec > start_sec else '%g,' % start_sec

    segs_iter, info = model.transcribe(audio_path, **kwargs)
    out = []
    for seg in segs_iter:
        words = []
        for w in (seg.words or []):
            wtxt = (w.word or '').strip()
            if not wtxt:
                continue
            words.append({'w': wtxt, 'start': round(float(w.start), 3), 'end': round(float(w.end), 3)})
        out.append({
            'text': (seg.text or '').strip(),
            'start': round(float(seg.start), 3),
            'end': round(float(seg.end), 3),
            'words': words,
        })
        sys.stderr.write('seg [%.2f-%.2f] %s\n' % (seg.start, seg.end, seg.text[:80]))
        sys.stderr.flush()
    sys.stdout.write(json.dumps({'ok': True, 'segments': out, 'duration': float(getattr(info, 'duration', 0) or 0)}) + '\n')
    sys.stdout.flush()
    return 0


if __name__ == '__main__':
    sys.exit(main())
