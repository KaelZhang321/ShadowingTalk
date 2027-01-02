"""Standalone, single-library cloud storage. No dependency on the legacy server."""

import argparse
import base64
import hashlib
import hmac
import json
import os
import re
import socket
import sys
import threading
import time
import urllib.error
import urllib.request
import uuid
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))
try:
    import soe_client
except Exception:  # pragma: no cover - deployment error, reported as 503 by endpoint
    soe_client = None

PREFIX = "/api/cloud/v1"
IDENT = re.compile(r"[A-Za-z0-9_-]{1,64}\Z", re.ASCII)
TYPES = {
    "video/mp4": "mp4",
    "audio/mp4": "m4a",
    "audio/mpeg": "mp3",
    "audio/wav": "wav",
}
JSON_LIMIT = 2 * 1024 * 1024
SOE_JSON_LIMIT = 12 * 1024 * 1024
BLOCK = 1024 * 1024


class Failure(Exception):
    def __init__(self, status, code, message):
        self.status, self.code, self.message = status, code, message


def fail(status, code, message):
    raise Failure(status, code, message)


def identifier(value):
    if not isinstance(value, str) or not IDENT.fullmatch(value):
        fail(400, "invalid_id", "Invalid identifier")
    return value


def text(value, maximum, empty=False):
    if (
        not isinstance(value, str)
        or len(value) > maximum
        or (not empty and not value.strip())
    ):
        fail(400, "invalid_metadata", "Invalid text field")
    return value


def optional_int(value, low=0, high=604800000):
    if type(value) is not int or not low <= value <= high:
        fail(400, "invalid_metadata", "Invalid numeric field")
    return value


def optional_number(value):
    if type(value) not in (int, float) or not 0 <= value <= 100000:
        fail(400, "invalid_metadata", "Invalid numeric field")
    return value


def optional_string_list(value, maximum_items, maximum_length):
    if not isinstance(value, list) or len(value) > maximum_items:
        fail(400, "invalid_metadata", "Invalid list field")
    return [text(item, maximum_length, True) for item in value]


def annotations(value):
    """Optional Mac study annotations; validated and preserved when present."""
    result = {}
    if "words" in value:
        words = value["words"]
        if not isinstance(words, list) or len(words) > 500:
            fail(400, "invalid_metadata", "Invalid words")
        clean_words = []
        for word in words:
            if not isinstance(word, dict):
                fail(400, "invalid_metadata", "Invalid word")
            item = {"w": text(word.get("w"), 200), "t": optional_int(word.get("t"))}
            if "e" in word:
                item["e"] = optional_int(word["e"])
            clean_words.append(item)
        result["words"] = clean_words
    if "changes" in value:
        changes = value["changes"]
        if not isinstance(changes, list) or len(changes) > 100:
            fail(400, "invalid_metadata", "Invalid changes")
        clean_changes = []
        for change in changes:
            if not isinstance(change, dict):
                fail(400, "invalid_metadata", "Invalid change")
            item = {
                "type": text(change.get("type"), 50),
                "from": text(change.get("from"), 200),
            }
            if "to" in change:
                item["to"] = text(change["to"], 200, True)
            if "hint" in change:
                item["hint"] = text(change["hint"], 500, True)
            clean_changes.append(item)
        result["changes"] = clean_changes
    if "chunks" in value:
        result["chunks"] = optional_string_list(value["chunks"], 100, 500)
    if "durMs" in value:
        result["durMs"] = optional_int(value["durMs"])
    return result


def metadata(value):
    if not isinstance(value, dict):
        fail(400, "invalid_metadata", "Expected object")
    result = {"id": identifier(value.get("id")), "title": text(value.get("title"), 500)}
    sections = value.get("sections")
    if not isinstance(sections, list) or len(sections) > 500:
        fail(400, "invalid_metadata", "Invalid sections")
    clean, ids, count = [], set(), 0
    for section in sections:
        if not isinstance(section, dict):
            fail(400, "invalid_metadata", "Invalid section")
        sid = identifier(section.get("id"))
        if sid in ids:
            fail(400, "invalid_metadata", "Duplicate section")
        ids.add(sid)
        sentences = section.get("sentences")
        if not isinstance(sentences, list) or len(sentences) > 10000:
            fail(400, "invalid_metadata", "Invalid sentences")
        rows, seen, previous = [], set(), -1
        for row in sentences:
            count += 1
            if count > 20000 or not isinstance(row, dict):
                fail(400, "invalid_metadata", "Too many or invalid sentences")
            rid = identifier(row.get("id"))
            start, end = row.get("startMs"), row.get("endMs")
            if (
                rid in seen
                or type(start) is not int
                or type(end) is not int
                or not 0 <= start < end <= 604800000
                or start < previous
            ):
                fail(400, "invalid_metadata", "Invalid sentence timing or identifier")
            seen.add(rid)
            previous = start
            sentence = dict(
                id=rid,
                text=text(row.get("text"), 20000),
                translation=text(row.get("translation"), 20000, True),
                startMs=start,
                endMs=end,
            )
            sentence.update(annotations(row))
            rows.append(sentence)
        clean_section = dict(
            id=sid, title=text(section.get("title"), 500), sentences=rows
        )
        for key in ("startMs", "endMs"):
            if key in section:
                clean_section[key] = optional_int(section[key])
        for key, maximum in (
            ("startLabel", 50),
            ("endLabel", 50),
            ("level", 100),
            ("levelBasis", 500),
            ("difficulty", 50),
        ):
            if key in section:
                clean_section[key] = text(section[key], maximum, True)
        if "wpm" in section:
            clean_section["wpm"] = optional_number(section["wpm"])
        if "changes" in section:
            clean_section["changes"] = optional_string_list(
                section["changes"], 100, 500
            )
        clean.append(clean_section)
    result["sections"] = clean
    return result


class Library:
    def __init__(
        self, directory, max_media_bytes=500 * 1024**2, max_storage_bytes=5 * 1024**3
    ):
        raw = Path(directory).absolute()
        if any(p.is_symlink() for p in (raw, *raw.parents)):
            raise ValueError("Data directory must not contain symbolic links")
        raw.mkdir(parents=True, exist_ok=True, mode=0o700)
        raw.chmod(0o700)
        self.root = raw.resolve()
        self.lock = threading.RLock()
        self.state_lock = threading.RLock()
        self.max_media_bytes, self.max_storage_bytes = (
            max_media_bytes,
            max_storage_bytes,
        )
        self.index = self.root / "manifest.json"
        self.items = {}
        self.check_files()
        if self.index.exists():
            try:
                self.items = json.loads(self.index.read_text("utf-8"))
                if not isinstance(self.items, dict):
                    raise ValueError()
                for key, item in self.items.items():
                    if (
                        metadata(item)["id"] != key
                        or type(item["version"]) is not int
                        or item["version"] < 1
                    ):
                        raise ValueError()
                    text(item["updatedAt"], 100)
                    media = item["media"]
                    if media is not None:
                        name = media["filename"]
                        if not re.fullmatch(r"[0-9a-f]{32}\.(mp4|m4a|mp3|wav)", name):
                            raise ValueError()
                        path = self.root / name
                        if (
                            media["contentType"] not in TYPES
                            or type(media["bytes"]) is not int
                            or media["bytes"] < 1
                            or path.stat().st_size != media["bytes"]
                            or not re.fullmatch(r"[0-9a-f]{64}", media["sha256"])
                        ):
                            raise ValueError()
            except Exception as exc:
                raise ValueError(
                    "Stored library is invalid; restore from backup"
                ) from exc

    def check_files(self):
        for path in self.root.iterdir():
            if path.is_symlink() or not path.is_file():
                raise ValueError("Unsafe entry in data directory")

    def usage(self):
        self.check_files()
        return sum(p.stat().st_size for p in self.root.iterdir())

    def commit(self, item):
        candidate = dict(self.items)
        candidate[item["id"]] = item
        payload = json.dumps(
            candidate, ensure_ascii=False, separators=(",", ":")
        ).encode()
        if self.usage() + len(payload) > self.max_storage_bytes:
            fail(507, "storage_limit", "Storage quota exceeded")
        temporary = self.root / (uuid.uuid4().hex + ".tmp")
        try:
            with temporary.open("xb") as stream:
                os.chmod(temporary, 0o600)
                stream.write(payload)
                stream.flush()
                os.fsync(stream.fileno())
            os.replace(temporary, self.index)
            self.items = candidate
        finally:
            temporary.unlink(missing_ok=True)

    def updated(self, content, old):
        return dict(
            content,
            version=old["version"] + 1 if old else 1,
            updatedAt=datetime.now(timezone.utc).isoformat(timespec="milliseconds"),
            media=old["media"] if old else None,
        )


class CloudServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, library, token, auth_url=""):
        if not isinstance(token, str) or len(token) < 32:
            raise ValueError("SHADOW_CLOUD_TOKEN must contain at least 32 characters")
        self.library, self.token = library, token.encode("utf-8")
        self.auth_url = str(auth_url or "").strip()
        self._auth_cache = {}
        self._auth_cache_lock = threading.Lock()
        self._auth_opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        super().__init__(address, Handler)

    def authorize(self, authorization_header):
        supplied = str(authorization_header or "").encode("utf-8")
        if hmac.compare_digest(supplied, b"Bearer " + self.token):
            return True
        if not self.auth_url:
            return False
        if not str(authorization_header or "").startswith("Bearer "):
            return False
        raw_token = str(authorization_header)[7:].strip()
        if len(raw_token) < 16 or len(raw_token) > 256:
            return False
        cache_key = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()
        now = time.monotonic()
        with self._auth_cache_lock:
            cached = self._auth_cache.get(cache_key)
            if cached is not None and cached > now:
                return True
        req = urllib.request.Request(
            self.auth_url,
            headers={
                "Authorization": f"Bearer {raw_token}",
                "Accept": "application/json",
            },
            method="GET",
        )
        try:
            with self._auth_opener.open(req, timeout=3) as resp:
                if resp.status != 200:
                    return False
                data = json.loads(resp.read(4096).decode("utf-8"))
                if not isinstance(data, dict) or not data.get("ok"):
                    return False
        except (urllib.error.URLError, TimeoutError, ValueError, OSError):
            return False
        with self._auth_cache_lock:
            if len(self._auth_cache) > 512:
                self._auth_cache = {k: v for k, v in self._auth_cache.items() if v > now}
            self._auth_cache[cache_key] = now + 30.0
        return True


class Handler(BaseHTTPRequestHandler):
    server_version = "ShadowCloud/1"

    def setup(self):
        super().setup()
        self.connection.settimeout(15)

    def log_message(self, *_):
        pass  # Never log Authorization, query strings, or local paths.

    def reply(self, status, value):
        body = json.dumps(value, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def length(self, maximum):
        if self.headers.get("Transfer-Encoding"):
            fail(400, "unsupported_transfer", "Chunked transfer is not supported")
        values = self.headers.get_all("Content-Length", [])
        if not values:
            fail(411, "length_required", "Content-Length required")
        if len(values) != 1 or not re.fullmatch(r"[0-9]+", values[0]):
            fail(400, "invalid_length", "Invalid Content-Length")
        size = int(values[0])
        if size > maximum:
            fail(413, "too_large", "Request exceeds size limit")
        return size

    def do_GET(self):
        self.dispatch()

    do_HEAD = do_GET

    def do_POST(self):
        self.dispatch()

    def do_PUT(self):
        self.dispatch()

    def dispatch(self):
        self.close_connection = True
        try:
            path = urlsplit(self.path).path
            if path != PREFIX and not path.startswith(PREFIX + "/"):
                fail(404, "not_found", "Not found")
            if not self.server.authorize(self.headers.get("Authorization", "")):
                fail(401, "unauthorized", "Bearer authentication required")
            if self.command == "POST" and path == PREFIX + "/soe/evaluate":
                self.soe_evaluate()
            elif self.command in ("GET", "HEAD"):
                self.route(path)
            else:
                with self.server.library.lock:
                    self.route(path)
        except Failure as exc:
            self.reply(
                exc.status, {"error": {"code": exc.code, "message": exc.message}}
            )
        except (BrokenPipeError, ConnectionResetError):
            pass
        except (socket.timeout, TimeoutError):
            self.reply(
                408, {"error": {"code": "timeout", "message": "Request timed out"}}
            )
        except Exception:
            self.reply(
                500,
                {
                    "error": {
                        "code": "storage_error",
                        "message": "Operation failed safely",
                    }
                },
            )

    def soe_evaluate(self):
        """Tencent SOE-N sentence pronunciation assessment (slow network call)."""
        if self.headers.get_content_type() != "application/json":
            fail(415, "unsupported_type", "Expected application/json")
        length = self.length(SOE_JSON_LIMIT)
        body = self.rfile.read(length)
        if len(body) != length:
            fail(400, "incomplete_body", "Incomplete request body")
        try:
            value = json.loads(body)
        except (ValueError, UnicodeError):
            fail(400, "invalid_json", "Invalid JSON")
        if not isinstance(value, dict):
            fail(400, "invalid_request", "Expected object")
        ref_text = value.get("refText")
        audio_base64 = value.get("audioBase64")
        if (
            not isinstance(ref_text, str)
            or not ref_text.strip()
            or len(ref_text) > 2000
        ):
            fail(400, "invalid_request", "refText is required")
        if (
            not isinstance(audio_base64, str)
            or not audio_base64
            or len(audio_base64) > 11 * 1024 * 1024
        ):
            fail(400, "invalid_audio", "audioBase64 is required")
        if soe_client is None:
            fail(503, "soe_not_configured", "服务端缺少 soe_client.py")
        try:
            wav = base64.b64decode(audio_base64, validate=True)
        except Exception:
            fail(400, "invalid_audio", "Invalid base64 audio")
        try:
            pcm = soe_client.pcm_from_wav_bytes(wav)
        except Exception as exc:
            fail(400, "invalid_audio", f"无法读取 WAV 录音：{exc}")
        config_dir = os.environ.get("SHADOW_SOE_DIR") or str(self.server.library.root)
        try:
            cfg = soe_client.load_config(config_dir)
        except Exception:
            fail(503, "soe_not_configured", "尚未配置腾讯云口语评测密钥")
        if not all(
            str(cfg.get(k) or "").strip() for k in ("appId", "secretId", "secretKey")
        ):
            fail(503, "soe_not_configured", "尚未配置腾讯云口语评测密钥")
        if cfg.get("enabled") is False:
            fail(503, "soe_disabled", "腾讯云口语评测已在服务端关闭")
        try:
            result = soe_client.evaluate_pcm(pcm, ref_text.strip(), cfg, timeout=45)
        except ValueError as exc:
            fail(400, "invalid_request", str(exc))
        except Exception as exc:
            message = re.sub(
                r"(?i)(secretId|secretKey|signature|token)=[^&\s]+", r"\1=***", str(exc)
            )
            fail(502, "soe_failed", f"腾讯云评测失败：{message[:200]}")
        return self.reply(200, result)

    def route(self, path):
        lib = self.server.library
        read = self.command in ("GET", "HEAD")
        if path == PREFIX + "/health" and read:
            return self.reply(200, dict(version="1", status="ok"))
        if path == PREFIX + "/materials":
            if read:
                with lib.state_lock:
                    snapshot = [v for v in lib.items.values() if v["media"] is not None]
                return self.reply(
                    200,
                    {"items": snapshot},
                )
            if self.command == "POST":
                if self.headers.get_content_type() != "application/json":
                    fail(415, "unsupported_type", "Expected application/json")
                length = self.length(JSON_LIMIT)
                body = self.rfile.read(length)
                if len(body) != length:
                    fail(400, "incomplete_body", "Incomplete request body")
                try:
                    value = json.loads(body)
                except (ValueError, UnicodeError):
                    fail(400, "invalid_json", "Invalid JSON")
                content = metadata(value)
                item = lib.updated(content, lib.items.get(content["id"]))
                with lib.state_lock:
                    lib.commit(item)
                return self.reply(200, item)
        parts = path.removeprefix(PREFIX + "/materials/").split("/")
        if not path.startswith(PREFIX + "/materials/") or len(parts) not in (1, 2):
            fail(404, "not_found", "Not found")
        key = identifier(parts[0])
        with lib.state_lock:
            item = lib.items.get(key)
        if item is None:
            fail(404, "not_found", "Material not found")
        if len(parts) == 1 and read:
            return self.reply(200, item)
        if len(parts) == 2 and parts[1] == "media":
            if self.command == "PUT":
                return self.upload(item)
            if read:
                with lib.state_lock:
                    # Re-read the current immutable manifest and pin its file before
                    # a writer may replace the pointer and unlink the old name.
                    item = lib.items[key]
                    media = item["media"]
                    if media is None:
                        fail(404, "not_found", "Media not found")
                    path = lib.root / media["filename"]
                    if path.is_symlink() or not path.is_file():
                        fail(500, "storage_error", "Media unavailable")
                    stream = path.open("rb")
                    if os.fstat(stream.fileno()).st_size != media["bytes"]:
                        stream.close()
                        fail(500, "storage_error", "Media unavailable")
                with stream:
                    return self.download(item, stream)
        fail(405, "method_not_allowed", "Method not allowed")

    def upload(self, old):
        lib = self.server.library
        kind = self.headers.get("Content-Type", "")
        if kind not in TYPES:
            fail(415, "unsupported_type", "Unsupported media type")
        size = self.length(lib.max_media_bytes)
        if size == 0:
            fail(400, "empty_media", "Media must not be empty")
        if lib.usage() + size > lib.max_storage_bytes:
            fail(507, "storage_limit", "Storage quota exceeded")
        filename = uuid.uuid4().hex + "." + TYPES[kind]
        final = lib.root / filename
        temporary = lib.root / (uuid.uuid4().hex + ".tmp")
        committed = False
        try:
            digest, remaining = hashlib.sha256(), size
            with temporary.open("xb") as stream:
                os.chmod(temporary, 0o600)
                while remaining:
                    chunk = self.rfile.read(min(BLOCK, remaining))
                    if not chunk:
                        fail(400, "incomplete_body", "Incomplete request body")
                    stream.write(chunk)
                    digest.update(chunk)
                    remaining -= len(chunk)
                stream.flush()
                os.fsync(stream.fileno())
            os.replace(temporary, final)
            item = lib.updated({k: old[k] for k in ("id", "title", "sections")}, old)
            item["media"] = dict(
                filename=filename,
                contentType=kind,
                bytes=size,
                sha256=digest.hexdigest(),
            )
            with lib.state_lock:
                lib.commit(item)
                committed = True
                if old["media"]:
                    try:
                        (lib.root / old["media"]["filename"]).unlink()
                    except OSError:
                        pass  # Orphan remains quota-accounted; never roll back a committed manifest.
            return self.reply(200, item)
        finally:
            temporary.unlink(missing_ok=True)
            if not committed:
                final.unlink(missing_ok=True)

    def download(self, item, stream):
        media = item["media"]
        if media is None:
            fail(404, "not_found", "Media not found")
        size, start, end, status = media["bytes"], 0, media["bytes"] - 1, 200
        requested = self.headers.get("Range")
        if requested:
            match = re.fullmatch(r"bytes=(\d*)-(\d*)", requested)
            if match and any(match.groups()):
                a, b = match.groups()
                if a:
                    start, end = int(a), min(int(b), end) if b else end
                else:
                    start = max(0, size - int(b))
                    if int(b) == 0:
                        start = size
            else:
                start = size
            if start >= size or start > end:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{size}")
                self.send_header("Content-Length", "0")
                self.send_header("Accept-Ranges", "bytes")
                self.end_headers()
                return
            status = 206
        self.send_response(status)
        self.send_header("Content-Type", media["contentType"])
        self.send_header("Content-Length", str(end - start + 1))
        self.send_header("Accept-Ranges", "bytes")
        self.send_header(
            "Content-Disposition", f'inline; filename="{media["filename"]}"'
        )
        self.send_header("Cache-Control", "private, no-store")
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        if self.command != "HEAD":
            stream.seek(start)
            remaining = end - start + 1
            while remaining:
                chunk = stream.read(min(BLOCK, remaining))
                if not chunk:
                    break
                self.wfile.write(chunk)
                remaining -= len(chunk)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8091)
    parser.add_argument("--data-dir", required=True)
    parser.add_argument("--max-media-bytes", type=int, default=500 * 1024**2)
    parser.add_argument("--max-storage-bytes", type=int, default=5 * 1024**3)
    parser.add_argument("--auth-url", default=os.environ.get("SHADOW_AUTH_URL", ""))
    args = parser.parse_args()
    token = os.environ.get("SHADOW_CLOUD_TOKEN", "")
    if len(token) < 32:
        parser.error("SHADOW_CLOUD_TOKEN must contain at least 32 characters")
    if args.max_media_bytes < 1 or args.max_storage_bytes < 1:
        parser.error("Byte limits must be positive")
    try:
        library = Library(args.data_dir, args.max_media_bytes, args.max_storage_bytes)
        server = CloudServer((args.host, args.port), library, token, auth_url=args.auth_url)
    except (ValueError, OSError):
        parser.error(
            "Cannot initialize library safely; inspect configuration or restore backup"
        )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
