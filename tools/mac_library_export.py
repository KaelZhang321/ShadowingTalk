#!/usr/bin/env python3
"""Export the local Mac ShadowingTalk course library into Cloud v1 storage.

Reads video_cache from the Mac SQLite database plus local_engine/media/*.m4a and
uploads each course through tools/cloud_upload.py (or writes manifests with
--manifest-dir). The read-only SQLite access never modifies the Mac app data.

Usage:
  SHADOW_CLOUD_TOKEN=... python3 tools/mac_library_export.py \
      --server https://152.136.109.23 [--allow-insecure-local] \
      [--course-id imp_BV1YS4y1o7aq] [--manifest-dir /tmp/manifests]
"""

import argparse
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile


DEFAULT_DB = (
    Path.home() / "Library/Application Support/ParrotShadowing/shadowing.sqlite"
)
DEFAULT_MEDIA = (
    Path.home() / "Library/Application Support/ParrotShadowing/local_engine/media"
)
UPLOADER = Path(__file__).with_name("cloud_upload.py")


def load_courses(db_path):
    if not db_path.is_file():
        raise ValueError("Mac library database not found")
    uri = "file:" + str(db_path.resolve()) + "?mode=ro"
    connection = sqlite3.connect(uri, uri=True)
    try:
        rows = connection.execute(
            "SELECT vid, payload FROM video_cache ORDER BY vid"
        ).fetchall()
    finally:
        connection.close()
    courses = []
    for vid, raw in rows:
        try:
            data = json.loads(raw)
        except (TypeError, ValueError):
            raise ValueError(f"invalid cached course payload: {vid}")
        if not isinstance(data, dict) or not isinstance(data.get("sections"), list):
            continue
        title = data.get("title") or data.get("titleFull") or vid
        courses.append({"id": vid, "title": str(title), "data": data})
    return courses


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", type=Path, default=DEFAULT_DB)
    parser.add_argument("--media-dir", type=Path, default=DEFAULT_MEDIA)
    parser.add_argument("--server")
    parser.add_argument("--allow-insecure-local", action="store_true")
    parser.add_argument("--course-id", action="append", default=[])
    parser.add_argument("--manifest-dir", type=Path)
    parser.add_argument("--list", action="store_true")
    args = parser.parse_args(argv)
    try:
        courses = load_courses(args.db)
        if args.course_id:
            wanted = set(args.course_id)
            courses = [course for course in courses if course["id"] in wanted]
        if args.list:
            for course in courses:
                sections = course["data"]["sections"]
                count = sum(len(s.get("sentences", [])) for s in sections)
                print(
                    f"{course['id']}\t{sections.__len__()} sections\t{count} sentences\t{course['title']}"
                )
            return 0
        if not courses:
            raise ValueError("no matching courses found")
        if not args.server and not args.manifest_dir:
            raise ValueError("provide --server or --manifest-dir")
        token = os.environ.get("SHADOW_CLOUD_TOKEN", "")
        if args.server and (
            not token or any(ord(c) < 33 or ord(c) > 126 for c in token)
        ):
            raise ValueError("SHADOW_CLOUD_TOKEN is required for upload")
        if args.manifest_dir:
            args.manifest_dir.mkdir(parents=True, exist_ok=True)
        failures = 0
        for course in courses:
            vid = course["id"]
            media = args.media_dir / f"{vid}.m4a"
            if not media.is_file():
                print(f"skip {vid}: media not found", file=sys.stderr)
                failures += 1
                continue
            payload = {"sections": course["data"]["sections"]}
            if args.manifest_dir:
                target = args.manifest_dir / f"{vid}.json"
                target.write_text(
                    json.dumps(payload, ensure_ascii=False), encoding="utf-8"
                )
                print(f"wrote {target} ({target.stat().st_size} bytes)")
                continue
            with tempfile.NamedTemporaryFile(
                "w", suffix=".json", delete=False, encoding="utf-8"
            ) as temp:
                json.dump(payload, temp, ensure_ascii=False)
                manifest_path = temp.name
            try:
                command = [
                    sys.executable,
                    str(UPLOADER),
                    "--server",
                    args.server,
                    "--media",
                    str(media),
                    "--title",
                    course["title"],
                    "--id",
                    vid,
                    "--manifest",
                    manifest_path,
                ]
                if args.allow_insecure_local:
                    command.append("--allow-insecure-local")
                env = dict(os.environ, SHADOW_CLOUD_TOKEN=token)
                result = subprocess.run(
                    command,
                    env=env,
                    capture_output=True,
                    text=True,
                    timeout=3600,
                )
                if result.returncode == 0:
                    message = result.stdout.strip().splitlines()[-1]
                    print(f"ok {vid} {course['title']}: {message}")
                else:
                    failures += 1
                    detail = (
                        result.stderr.strip().splitlines()[-1]
                        if result.stderr.strip()
                        else "upload failed"
                    )
                    print(f"fail {vid} {course['title']}: {detail}", file=sys.stderr)
            finally:
                Path(manifest_path).unlink(missing_ok=True)
        return 1 if failures else 0
    except ValueError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
