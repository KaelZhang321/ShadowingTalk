#!/usr/bin/env python3
"""Upload only local, user-provided media; no downloads or credential files.

Usage: SHADOW_CLOUD_TOKEN=... python3 tools/cloud_upload.py \
    --server https://cloud.example --media lesson.mp4 --title 'My lesson' \
    --subtitles lesson.srt
Use --manifest video.json instead of --subtitles for cloud/Mac video JSON.
For custom_courses.json, --course-id selects exactly one course (required for
multi-course libraries). Local path fields are discarded, never sent to server.
IDs default to a stable UUID derived from media bytes and title. Re-running
uploads the whole file again; this is not resumable upload.
"""

import argparse
import hashlib
import http.client
import ipaddress
import json
import os
from pathlib import Path
import re
import ssl
import sys
from urllib.parse import quote, urlsplit
import uuid


CHUNK_SIZE = 256 * 1024
JSON_LIMIT = 2 * 1024 * 1024
MEDIA_TYPES = {
    ".mp4": "video/mp4",
    ".m4a": "audio/mp4",
    ".mp3": "audio/mpeg",
    ".wav": "audio/wav",
}


def server_url(value, allow_insecure=False):
    url = urlsplit(value)
    if (
        url.scheme not in ("https", "http")
        or not url.hostname
        or url.username is not None
        or url.password is not None
        or url.query
        or url.fragment
        or "?" in value
        or "#" in value
        or url.path not in ("", "/")
        or any(c.isspace() for c in value)
    ):
        raise ValueError(
            "invalid server URL (origin only; no credentials/query/fragment)"
        )
    _ = url.port
    if url.scheme == "http":
        local = url.hostname.lower() == "localhost"
        try:
            address = ipaddress.ip_address(url.hostname)
            # Explicit private ranges, not all addresses classified non-global.
            local = address.is_loopback or any(
                address in ipaddress.ip_network(net)
                for net in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "fc00::/7")
            )
        except ValueError:
            pass
        if not allow_insecure or not local:
            raise ValueError(
                "HTTP requires --allow-insecure-local and localhost/private IP literal"
            )
        if url.hostname.lower() == "localhost":
            # Do not resolve localhost through DNS/hosts when transmitting a token.
            authority = "127.0.0.1" + (f":{url.port}" if url.port is not None else "")
            url = url._replace(netloc=authority)
    return url


def text(value, name, maximum=20000):
    if not isinstance(value, str) or not value.strip() or len(value) > maximum:
        raise ValueError("invalid " + name)
    return value.strip()


def identifier(value):
    value = text(value, "id")
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", value):
        raise ValueError("invalid id")
    return value


def timestamp(value):
    match = re.fullmatch(r"(?:(\d{2,}):)?(\d{2}):(\d{2})[,.](\d{3})", value)
    if not match:
        raise ValueError("invalid subtitle timestamp")
    hours, minutes, seconds, millis = match.groups()
    if int(minutes) > 59 or int(seconds) > 59:
        raise ValueError("invalid subtitle timestamp")
    return ((int(hours or 0) * 60 + int(minutes)) * 60 + int(seconds)) * 1000 + int(
        millis
    )


def subtitles(content):
    content = content.lstrip("\ufeff").replace("\r\n", "\n").replace("\r", "\n")
    sentences = []
    for block in re.split(r"\n\s*\n", content.strip()):
        lines = block.splitlines()
        if lines and (
            lines[0].startswith("WEBVTT")
            or lines[0].split(" ", 1)[0] in ("NOTE", "STYLE", "REGION")
        ):
            continue
        if lines and "-->" not in lines[0]:
            lines = lines[1:]
        if not lines or "-->" not in lines[0]:
            raise ValueError("invalid subtitle cue")
        start, end = lines[0].split("-->", 1)
        sentences.append(
            {
                "text": " ".join(line.strip() for line in lines[1:]),
                "startMs": timestamp(start.strip()),
                "endMs": timestamp(end.strip().split()[0]),
            }
        )
    if not sentences:
        raise ValueError("subtitles must contain at least one sentence")
    return [{"id": "subtitles", "title": "Subtitles", "sentences": sentences}]


def manifest_sections(data, course_id=None):
    if not isinstance(data, dict):
        raise ValueError("manifest must be an object")
    if "items" in data:
        items = data["items"]
        if not isinstance(items, list) or not items:
            raise ValueError("empty or invalid course library")
        videos = [item.get("video") for item in items if isinstance(item, dict)]
        if course_id:
            videos = [
                v for v in videos if isinstance(v, dict) and v.get("id") == course_id
            ]
        if len(videos) != 1:
            raise ValueError("select exactly one course with --course-id")
        data = videos[0]
    elif course_id:
        video = data.get("video", data)
        if not isinstance(video, dict) or video.get("id") != course_id:
            raise ValueError("course id not found")
    if isinstance(data, dict):
        data = data.get("video", data)
    if not isinstance(data, dict) or not isinstance(data.get("sections"), list):
        raise ValueError("manifest requires sections array")
    return data["sections"]


def normalize_sections(sections, material_id):
    if not isinstance(sections, list) or len(sections) > 500:
        raise ValueError("invalid sections (maximum 500)")
    result, seen = [], set()
    total = 0
    for index, section in enumerate(sections):
        if not isinstance(section, dict) or not isinstance(
            section.get("sentences"), list
        ):
            raise ValueError("invalid section")
        total += len(section["sentences"])
        if len(section["sentences"]) > 10000 or total > 20000:
            raise ValueError("too many sentences (10000 per section, 20000 total)")
        sid = identifier(str(section.get("id", section.get("n", index + 1))))
        if sid in seen:
            raise ValueError("duplicate section id")
        seen.add(sid)
        sentences, sentence_ids = [], set()
        previous = -1
        for number, sentence in enumerate(section["sentences"]):
            if not isinstance(sentence, dict):
                raise ValueError("invalid sentence")
            start, end = sentence.get("startMs"), sentence.get("endMs")
            if (
                type(start) is not int
                or type(end) is not int
                or start < 0
                or end <= start
                or end > 604800000
                or start < previous
            ):
                raise ValueError("invalid sentence timing")
            previous = start
            sentence_id = identifier(
                sentence.get(
                    "id",
                    str(
                        uuid.uuid5(
                            uuid.NAMESPACE_URL,
                            f"{material_id}/{sid}/{number}/{start}/{end}",
                        )
                    ),
                )
            )
            if sentence_id in sentence_ids:
                raise ValueError("duplicate sentence id")
            sentence_ids.add(sentence_id)
            translation = sentence.get("translation", sentence.get("zh", ""))
            if not isinstance(translation, str) or len(translation) > 20000:
                raise ValueError("invalid translation")
            clean_sentence = {
                "id": sentence_id,
                "text": text(sentence.get("text"), "sentence text"),
                "translation": translation,
                "startMs": start,
                "endMs": end,
            }
            clean_sentence.update(study_annotations(sentence))
            sentences.append(clean_sentence)
        clean_section = {
            "id": sid,
            "title": text(
                section.get("title", f"Section {index + 1}"), "section title", 500
            ),
            "sentences": sentences,
        }
        for key in ("startMs", "endMs"):
            if key in section:
                value = section[key]
                if type(value) is not int or not 0 <= value <= 604800000:
                    raise ValueError("invalid section timing")
                clean_section[key] = value
        for key, maximum in (
            ("startLabel", 50),
            ("endLabel", 50),
            ("level", 100),
            ("levelBasis", 500),
            ("difficulty", 50),
        ):
            if key in section:
                value = section[key]
                if not isinstance(value, str) or len(value) > maximum:
                    raise ValueError("invalid section field")
                clean_section[key] = value
        if "wpm" in section:
            value = section["wpm"]
            if type(value) not in (int, float) or not 0 <= value <= 100000:
                raise ValueError("invalid section wpm")
            clean_section["wpm"] = value
        if "changes" in section:
            value = section["changes"]
            if not isinstance(value, list) or len(value) > 100:
                raise ValueError("invalid section changes")
            clean_section["changes"] = [
                text(item, "section change", 500) for item in value
            ]
        result.append(clean_section)
    return result


def study_annotations(sentence):
    """Carry optional Mac study annotations (word timings, liaison hints)."""
    result = {}
    if "durMs" in sentence:
        value = sentence["durMs"]
        if type(value) is not int or not 0 <= value <= 604800000:
            raise ValueError("invalid sentence durMs")
        result["durMs"] = value
    if "words" in sentence:
        words = sentence["words"]
        if not isinstance(words, list) or len(words) > 500:
            raise ValueError("invalid words")
        clean = []
        for word in words:
            if not isinstance(word, dict):
                raise ValueError("invalid word")
            item = {
                "w": text(word.get("w"), "word", 200),
                "t": word.get("t"),
            }
            if type(item["t"]) is not int or not 0 <= item["t"] <= 604800000:
                raise ValueError("invalid word timing")
            if "e" in word:
                if type(word["e"]) is not int or not 0 <= word["e"] <= 604800000:
                    raise ValueError("invalid word timing")
                item["e"] = word["e"]
            clean.append(item)
        result["words"] = clean
    if "changes" in sentence:
        changes = sentence["changes"]
        if not isinstance(changes, list) or len(changes) > 100:
            raise ValueError("invalid changes")
        clean = []
        for change in changes:
            if not isinstance(change, dict):
                raise ValueError("invalid change")
            item = {
                "type": text(change.get("type"), "change type", 50),
                "from": text(change.get("from"), "change text", 200),
            }
            if "to" in change:
                value = change["to"]
                if not isinstance(value, str) or len(value) > 200:
                    raise ValueError("invalid change")
                item["to"] = value
            if "hint" in change:
                value = change["hint"]
                if not isinstance(value, str) or len(value) > 500:
                    raise ValueError("invalid change")
                item["hint"] = value
            clean.append(item)
        result["changes"] = clean
    if "chunks" in sentence:
        chunks = sentence["chunks"]
        if not isinstance(chunks, list) or len(chunks) > 100:
            raise ValueError("invalid chunks")
        result["chunks"] = [text(chunk, "chunk", 500) for chunk in chunks]
    return result


def request(url, token, method, path, body, size, content_type):
    cls = (
        http.client.HTTPSConnection
        if url.scheme == "https"
        else http.client.HTTPConnection
    )
    kwargs = {"timeout": 30}
    if url.scheme == "https":
        kwargs["context"] = ssl.create_default_context()
    conn = cls(url.hostname, url.port, **kwargs)
    try:
        conn.putrequest(method, path)
        conn.putheader("Authorization", "Bearer " + token)
        conn.putheader("Content-Type", content_type)
        conn.putheader("Content-Length", str(size))
        conn.endheaders()
        if isinstance(body, bytes):
            conn.send(body)
        else:
            remaining = size
            while remaining:
                chunk = body.read(min(CHUNK_SIZE, remaining))
                if not chunk:
                    raise ValueError("media changed during upload")
                conn.send(chunk)
                remaining -= len(chunk)
        response = conn.getresponse()
        if not 200 <= response.status < 300:
            raise ValueError(
                f"{method} failed: HTTP {response.status} (redirects not followed)"
            )
        # Response bodies are deliberately not logged, trusted, or required.
    finally:
        conn.close()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--server", required=True)
    parser.add_argument("--media", required=True, type=Path)
    parser.add_argument("--title", required=True)
    parser.add_argument("--id")
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--subtitles", type=Path)
    source.add_argument("--manifest", type=Path)
    parser.add_argument("--course-id")
    parser.add_argument("--allow-insecure-local", action="store_true")
    args = parser.parse_args(argv)
    try:
        url = server_url(args.server, args.allow_insecure_local)
        token = os.environ.get("SHADOW_CLOUD_TOKEN", "")
        if not token or any(ord(c) < 33 or ord(c) > 126 for c in token):
            raise ValueError("SHADOW_CLOUD_TOKEN must contain a valid token")
        title = text(args.title, "title", 500)
        content_type = MEDIA_TYPES.get(args.media.suffix.lower())
        if not content_type:
            raise ValueError("unsupported media extension")
        if args.course_id and not args.manifest:
            raise ValueError("--course-id requires --manifest")
        with args.media.open("rb") as media:
            size = os.fstat(media.fileno()).st_size
            if size <= 0 or not args.media.is_file():
                raise ValueError("media must be a nonempty regular file")
            digest = hashlib.sha256()
            while True:
                chunk = media.read(CHUNK_SIZE)
                if not chunk:
                    break
                digest.update(chunk)
            material_id = (
                identifier(args.id)
                if args.id
                else str(
                    uuid.uuid5(uuid.NAMESPACE_URL, digest.hexdigest() + "/" + title)
                )
            )
            sections = []
            if args.subtitles:
                sections = subtitles(args.subtitles.read_text(encoding="utf-8-sig"))
            elif args.manifest:
                sections = manifest_sections(
                    json.loads(args.manifest.read_text(encoding="utf-8-sig")),
                    args.course_id,
                )
            payload = json.dumps(
                {
                    "id": material_id,
                    "title": title,
                    "sections": normalize_sections(sections, material_id),
                },
                ensure_ascii=False,
            ).encode("utf-8")
            if len(payload) > JSON_LIMIT:
                raise ValueError("material JSON exceeds 2 MiB")
            media.seek(0)
            if url.scheme == "http":
                print(
                    "WARNING: insecure HTTP for local development only", file=sys.stderr
                )
            request(
                url,
                token,
                "POST",
                "/api/cloud/v1/materials",
                payload,
                len(payload),
                "application/json",
            )
            request(
                url,
                token,
                "PUT",
                "/api/cloud/v1/materials/" + quote(material_id, safe="") + "/media",
                media,
                size,
                content_type,
            )
        print(f"success id={material_id} bytes={size}")
        return 0
    except (ValueError, OSError, http.client.HTTPException, TypeError, KeyError):
        # Never echo exception strings containing paths, URLs, tokens or server bodies.
        error = sys.exc_info()[1]
        message = (
            str(error)
            if isinstance(error, ValueError)
            and not isinstance(error, json.JSONDecodeError)
            else "invalid input or network failure"
        )
        if "token" in locals() and token:
            message = message.replace(token, "[redacted]")
        print("failure: " + message, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
