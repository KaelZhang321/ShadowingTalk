#!/usr/bin/env python3
"""按视频文件 MD5 索引的课程字幕、中文翻译、逐句语法精讲与思维导图云端同步存储。

存储结构（原子写盘，线程安全）：
  <data_dir>/video_sync/index.json          # md5 -> 摘要信息（供上传前毫秒级查询）
  <data_dir>/video_sync/<md5>.json          # 完整课程包：{md5, video, aiLessons, mindMap, updatedAt, ...}
"""

from __future__ import annotations

import json
import os
import re
import threading
import time
from typing import Any, Dict, List, Optional

MD5_RE = re.compile(r"^[0-9a-f]{32}$")


def normalize_md5(raw: Any) -> str:
    s = str(raw or "").strip().lower()
    return s if MD5_RE.match(s) else ""


def _atomic_write_json(path: str, obj: Any) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = f"{path}.{os.getpid()}.{threading.get_ident()}.tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(obj, f, ensure_ascii=False, separators=(",", ":"))
    os.replace(tmp, path)


def _strip_local_paths(video: Dict[str, Any]) -> Dict[str, Any]:
    """清理本机私有文件路径，防止把源设备绝对路径同步给其他设备。"""
    clean = dict(video)
    clean["localVideoPath"] = ""
    if isinstance(clean.get("thumbnail"), str) and clean["thumbnail"].startswith("file://"):
        clean["thumbnail"] = ""
    return clean


def _merge_ai_lessons(old_cards: List[Dict[str, Any]], new_cards: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """按 startMs 合并精讲卡：高质量大模型卡优先于 local-fallback，绝不丢失已有精讲。"""
    merged: Dict[int, Dict[str, Any]] = {}
    for card in old_cards:
        if isinstance(card, dict) and "startMs" in card:
            merged[int(card["startMs"])] = card
    for card in new_cards:
        if not isinstance(card, dict) or "startMs" not in card:
            continue
        key = int(card["startMs"])
        prev = merged.get(key)
        if prev is None:
            merged[key] = card
            continue
        prev_is_fallback = str(prev.get("model") or "") == "local-fallback"
        new_is_fallback = str(card.get("model") or "") == "local-fallback"
        if new_is_fallback and not prev_is_fallback:
            # 保留已有大模型精讲，不让本地兜底覆盖
            continue
        new_has_body = bool(str(card.get("grammar") or "").strip() or str(card.get("sound") or "").strip())
        if new_has_body:
            merged[key] = card
    return [merged[k] for k in sorted(merged.keys())]


def _compute_counts(video: Dict[str, Any], ai_lessons: List[Dict[str, Any]]) -> Dict[str, Any]:
    sections = video.get("sections") if isinstance(video.get("sections"), list) else []
    total_sents = 0
    zh_done = 0
    ready_starts = {
        int(c["startMs"])
        for c in ai_lessons
        if isinstance(c, dict)
        and "startMs" in c
        and (str(c.get("grammar") or "").strip() or str(c.get("sound") or "").strip() or str(c.get("tip") or "").strip())
    }
    lessons_done = 0
    for sec in sections:
        sents = sec.get("sentences") if isinstance(sec, dict) and isinstance(sec.get("sentences"), list) else []
        for s in sents:
            if not isinstance(s, dict):
                continue
            total_sents += 1
            if str(s.get("zh") or "").strip():
                zh_done += 1
            if int(s.get("startMs") or 0) in ready_starts:
                lessons_done += 1
    return {
        "totalSections": len(sections),
        "totalSentences": total_sents or int(video.get("totalSentences") or 0),
        "zhDone": zh_done,
        "lessonsDone": lessons_done,
    }


class VideoSyncStore:
    def __init__(self, data_dir: str) -> None:
        self.base_dir = os.path.join(data_dir, "video_sync")
        self.index_path = os.path.join(self.base_dir, "index.json")
        self._lock = threading.Lock()
        self._index: Dict[str, Dict[str, Any]] = {}
        os.makedirs(self.base_dir, exist_ok=True)
        self._load_index()

    def _load_index(self) -> None:
        if not os.path.exists(self.index_path):
            return
        try:
            with open(self.index_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict):
                self._index = {k: v for k, v in data.items() if normalize_md5(k) and isinstance(v, dict)}
        except Exception:
            self._index = {}

    def _bundle_path(self, md5: str) -> str:
        return os.path.join(self.base_dir, f"{md5}.json")

    def _audio_path(self, md5: str) -> str:
        return os.path.join(self.base_dir, f"{md5}.m4a")

    def _audio_meta(self, md5: str) -> Dict[str, Any]:
        ap = self._audio_path(md5)
        if os.path.exists(ap):
            try:
                sz = int(os.path.getsize(ap))
                if sz > 0:
                    return {"hasAudio": True, "audioSizeBytes": sz}
            except OSError:
                pass
        return {"hasAudio": False, "audioSizeBytes": 0}

    def audio_file_path(self, raw_md5: Any) -> Optional[str]:
        md5 = normalize_md5(raw_md5)
        if not md5:
            return None
        ap = self._audio_path(md5)
        if os.path.exists(ap) and os.path.getsize(ap) > 0:
            return ap
        return None

    def save_audio(self, raw_md5: Any, stream: Any, content_length: int, max_bytes: int = 300 * 1024 * 1024) -> Dict[str, Any]:
        md5 = normalize_md5(raw_md5)
        if not md5:
            raise ValueError("无效的视频 MD5（必须为 32 位十六进制字符串）")
        if content_length <= 0:
            raise ValueError("音频内容为空（Content-Length 必须大于 0）")
        if content_length > max_bytes:
            raise ValueError(f"音频文件超过上限（最大 {max_bytes // (1024 * 1024)} MB，请勿上传原始视频）")

        ap = self._audio_path(md5)
        os.makedirs(self.base_dir, exist_ok=True)
        tmp = f"{ap}.{os.getpid()}.{threading.get_ident()}.tmp"
        remaining = content_length
        written = 0
        try:
            with open(tmp, "wb") as f:
                while remaining > 0:
                    chunk = stream.read(min(262144, remaining))
                    if not chunk:
                        break
                    f.write(chunk)
                    written += len(chunk)
                    remaining -= len(chunk)
            if written <= 0:
                raise ValueError("未读取到有效音频数据")
            with self._lock:
                os.replace(tmp, ap)
                now = int(time.time())
                entry = self._index.get(md5)
                if entry is not None:
                    entry["hasAudio"] = True
                    entry["audioSizeBytes"] = written
                    entry["updatedAt"] = max(int(entry.get("updatedAt") or 0), now)
                    _atomic_write_json(self.index_path, self._index)
                    return dict(entry)
                return {
                    "md5": md5,
                    "hasAudio": True,
                    "audioSizeBytes": written,
                    "updatedAt": now,
                }
        except Exception:
            try:
                if os.path.exists(tmp):
                    os.remove(tmp)
            except OSError:
                pass
            raise

    def check(self, raw_md5: Any) -> Optional[Dict[str, Any]]:
        md5 = normalize_md5(raw_md5)
        if not md5:
            return None
        with self._lock:
            entry = self._index.get(md5)
            if entry and os.path.exists(self._bundle_path(md5)):
                res = dict(entry)
                res.update(self._audio_meta(md5))
                return res
            # 容错：若文件存在但索引缺失则重建摘要
            fp = self._bundle_path(md5)
            if os.path.exists(fp):
                try:
                    with open(fp, "r", encoding="utf-8") as f:
                        bundle = json.load(f)
                    summary = self._build_summary(md5, bundle)
                    self._index[md5] = summary
                    _atomic_write_json(self.index_path, self._index)
                    return dict(summary)
                except Exception:
                    return None
            return None

    def pull(self, raw_md5: Any) -> Optional[Dict[str, Any]]:
        md5 = normalize_md5(raw_md5)
        if not md5:
            return None
        with self._lock:
            fp = self._bundle_path(md5)
            if not os.path.exists(fp):
                return None
            try:
                with open(fp, "r", encoding="utf-8") as f:
                    bundle = json.load(f)
                if isinstance(bundle, dict):
                    bundle.update(self._audio_meta(md5))
                    return bundle
                return None
            except Exception:
                return None

    def push(
        self,
        raw_md5: Any,
        video: Dict[str, Any],
        ai_lessons: Optional[List[Dict[str, Any]]] = None,
        mind_map: Optional[Dict[str, Any]] = None,
        source_device: str = "mac",
    ) -> Dict[str, Any]:
        md5 = normalize_md5(raw_md5)
        if not md5:
            raise ValueError("无效的视频 MD5（必须为 32 位十六进制字符串）")
        if not isinstance(video, dict) or not video.get("sections"):
            raise ValueError("课程数据缺少有效小节（sections）")

        clean_video = _strip_local_paths(video)
        clean_video["videoMd5"] = md5
        if not clean_video.get("mediaHash"):
            clean_video["mediaHash"] = md5
        incoming_lessons = [c for c in (ai_lessons or []) if isinstance(c, dict)]

        with self._lock:
            fp = self._bundle_path(md5)
            existing: Optional[Dict[str, Any]] = None
            if os.path.exists(fp):
                try:
                    with open(fp, "r", encoding="utf-8") as f:
                        existing = json.load(f)
                except Exception:
                    existing = None

            old_lessons = (existing.get("aiLessons") if isinstance(existing, dict) else None) or []
            merged_lessons = _merge_ai_lessons(old_lessons, incoming_lessons)

            # 若服务器已有更完整译文，回填到新推送中缺失译文的句子
            if isinstance(existing, dict) and isinstance(existing.get("video"), dict):
                old_zh_by_start: Dict[int, str] = {}
                for sec in existing["video"].get("sections") or []:
                    for s in (sec.get("sentences") or []):
                        z = str(s.get("zh") or "").strip()
                        if z:
                            old_zh_by_start[int(s.get("startMs") or 0)] = z
                if old_zh_by_start:
                    for sec in clean_video.get("sections") or []:
                        for s in (sec.get("sentences") or []):
                            if not str(s.get("zh") or "").strip():
                                hit = old_zh_by_start.get(int(s.get("startMs") or 0))
                                if hit:
                                    s["zh"] = hit

            final_mind_map = mind_map if isinstance(mind_map, dict) else (existing.get("mindMap") if isinstance(existing, dict) else None)
            now = int(time.time())
            counts = _compute_counts(clean_video, merged_lessons)
            enrich_state = "ready_full" if (counts["totalSentences"] > 0 and counts["zhDone"] >= counts["totalSentences"] and counts["lessonsDone"] >= counts["totalSentences"]) else (
                (clean_video.get("enrichmentStatus") or {}).get("state") or "partial"
            )
            bundle = {
                "md5": md5,
                "video": clean_video,
                "aiLessons": merged_lessons,
                "mindMap": final_mind_map,
                "sourceDevice": str(source_device or "mac")[:40],
                "updatedAt": now,
                "enrichmentState": enrich_state,
            }
            _atomic_write_json(fp, bundle)
            summary = self._build_summary(md5, bundle)
            self._index[md5] = summary
            _atomic_write_json(self.index_path, self._index)
            return dict(summary)

    def _build_summary(self, md5: str, bundle: Dict[str, Any]) -> Dict[str, Any]:
        video = bundle.get("video") if isinstance(bundle.get("video"), dict) else {}
        lessons = bundle.get("aiLessons") if isinstance(bundle.get("aiLessons"), list) else []
        counts = _compute_counts(video, lessons)
        audio_meta = self._audio_meta(md5)
        return {
            "md5": md5,
            "title": str(video.get("title") or "未命名本地视频"),
            "durationSec": int(video.get("durationSec") or 0),
            "level": str(video.get("level") or ""),
            "wpm": int(video.get("wpm") or 0),
            "captionsKind": str(video.get("captionsKind") or ""),
            "totalSections": counts["totalSections"],
            "totalSentences": counts["totalSentences"],
            "zhDone": counts["zhDone"],
            "lessonsDone": counts["lessonsDone"],
            "hasMindMap": isinstance(bundle.get("mindMap"), dict) and bool(bundle.get("mindMap")),
            "hasAudio": audio_meta["hasAudio"],
            "audioSizeBytes": audio_meta["audioSizeBytes"],
            "enrichmentState": str(bundle.get("enrichmentState") or ""),
            "sourceDevice": str(bundle.get("sourceDevice") or ""),
            "updatedAt": int(bundle.get("updatedAt") or 0),
        }
