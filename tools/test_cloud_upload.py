"""Focused upload tests without external network or real credentials."""

import contextlib
import io
import json
import os
from pathlib import Path
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from unittest.mock import patch

from tools import cloud_upload as upload

TOKEN = "unit-test-token-only"


class UploadTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.media = self.root / "lesson.mp4"
        self.raw = bytes(range(256)) * 2200
        self.media.write_bytes(self.raw)
        self.requests = []
        self.status = {}
        owner = self

        class Handler(BaseHTTPRequestHandler):
            def do_POST(self):
                self.handle_upload()

            def do_PUT(self):
                self.handle_upload()

            def handle_upload(self):
                data = self.rfile.read(int(self.headers["Content-Length"]))
                owner.requests.append(
                    (self.command, self.path, dict(self.headers), data)
                )
                self.send_response(owner.status.get(self.command, 200))
                self.send_header("Location", "/must-not-follow")
                self.send_header("Content-Length", "2")
                self.end_headers()
                self.wfile.write(b"{}")

            def log_message(self, *args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.addCleanup(self.stop_server)
        self.url = f"http://127.0.0.1:{self.server.server_port}"

    def stop_server(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def run_cli(self, *extra, token=TOKEN):
        out, err = io.StringIO(), io.StringIO()
        with (
            patch.dict(os.environ, {"SHADOW_CLOUD_TOKEN": token}),
            contextlib.redirect_stdout(out),
            contextlib.redirect_stderr(err),
        ):
            code = upload.main(
                [
                    "--server",
                    self.url,
                    "--allow-insecure-local",
                    "--media",
                    str(self.media),
                    "--title",
                    "Lesson",
                    *extra,
                ]
            )
        self.assertNotIn(TOKEN, out.getvalue() + err.getvalue())
        return code, out.getvalue(), err.getvalue()

    def write_json(self, data):
        path = self.root / "manifest.json"
        path.write_text(json.dumps(data), encoding="utf-8")
        return str(path)

    def test_wire_no_subtitles_stable_id(self):
        code, out, err = self.run_cli()
        self.assertEqual(code, 0, err)
        self.assertIn("bytes=" + str(len(self.raw)), out)
        self.assertIn("development", err)
        post, put = self.requests
        payload = json.loads(post[3])
        self.assertEqual(payload["sections"], [])
        self.assertEqual(post[:2], ("POST", "/api/cloud/v1/materials"))
        self.assertEqual(
            put[:2], ("PUT", "/api/cloud/v1/materials/" + payload["id"] + "/media")
        )
        self.assertEqual(put[3], self.raw)
        for request in self.requests:
            self.assertEqual(request[2]["Authorization"], "Bearer " + TOKEN)
            self.assertEqual(int(request[2]["Content-Length"]), len(request[3]))
        self.assertEqual(put[2]["Content-Type"], "video/mp4")
        self.assertEqual(self.run_cli()[0], 0)
        self.assertEqual(json.loads(self.requests[2][3])["id"], payload["id"])

    def test_srt_and_vtt(self):
        for name, content in [
            (
                "srt",
                "1\n00:00:01,250 --> 00:00:03,500\nHello\nworld\n\n00:00:04,000 --> 00:00:05,000\nAgain",
            ),
            (
                "vtt",
                "WEBVTT\n\ncue-name\n00:01.250 --> 00:03.500 align:start\nHello\nworld\n\n00:04.000 --> 00:05.000\nAgain",
            ),
        ]:
            with self.subTest(name=name):
                path = self.root / ("captions." + name)
                path.write_text(content)
                self.assertEqual(self.run_cli("--subtitles", str(path))[0], 0)
                sentences = json.loads(self.requests[-2][3])["sections"][0]["sentences"]
                self.assertEqual(sentences[0]["text"], "Hello world")
                self.assertEqual(
                    (sentences[0]["startMs"], sentences[0]["endMs"]), (1250, 3500)
                )
                self.assertEqual(len(sentences), 2)

    def test_mac_library_multiple_sections(self):
        video = {
            "id": "mac-course",
            "audioPath": "/private/secret",
            "sections": [
                {
                    "n": n,
                    "sentences": [
                        {
                            "text": "Hi",
                            "zh": "你好",
                            "startMs": n * 1000,
                            "endMs": n * 1000 + 500,
                        }
                    ],
                }
                for n in (1, 2)
            ],
        }
        path = self.write_json(
            {
                "items": [
                    {"video": video, "audioPath": "/private/local"},
                    {"video": {"id": "other", "sections": []}},
                ]
            }
        )
        self.assertEqual(self.run_cli("--manifest", path)[0], 1)
        self.assertEqual(self.requests, [])
        args = ("--manifest", path, "--course-id", "mac-course", "--id", "chosen")
        self.assertEqual(self.run_cli(*args)[0], 0)
        payload = json.loads(self.requests[-2][3])
        self.assertEqual([s["id"] for s in payload["sections"]], ["1", "2"])
        self.assertEqual(payload["sections"][0]["sentences"][0]["translation"], "你好")
        self.assertNotIn("/private", json.dumps(payload))
        self.assertEqual(self.run_cli(*args)[0], 0)
        self.assertEqual(self.requests[0][3], self.requests[2][3])
        for data in (video, {"video": video}, payload):
            self.assertEqual(len(upload.manifest_sections(data)), 2)

    def test_bad_urls(self):
        for url in [
            "http://example.com",
            "http://8.8.8.8",
            "http://private.example",
            "https://user:pass@example.com",
            "https://example.com?q=1",
            "https://example.com#x",
            "https://example.com/path",
            "ftp://localhost",
            "https://example.com:bad",
            "http://169.254.169.254",
        ]:
            with self.subTest(url=url), self.assertRaises(ValueError):
                upload.server_url(url, True)
        with self.assertRaises(ValueError):
            upload.server_url("http://localhost")
        for url in (
            "http://localhost",
            "http://127.0.0.1",
            "http://[::1]",
            "http://10.1.2.3",
            "http://192.168.1.2",
            "http://[fd00::1]",
        ):
            upload.server_url(url, True)

    def test_bad_inputs_never_post(self):
        malformed = self.root / "bad.srt"
        for content in (
            "",
            "1\nnot a time\nHi",
            "00:00:02,000 --> 00:00:01,000\nHi",
            "00:00:01,000 --> 00:00:02,000\n",
        ):
            malformed.write_text(content)
            self.assertEqual(self.run_cli("--subtitles", str(malformed))[0], 1)
        for data in (
            {},
            {"sections": [{}]},
            {"sections": [{"sentences": [{"text": "x", "startMs": True, "endMs": 3}]}]},
            {"items": []},
        ):
            self.assertEqual(self.run_cli("--manifest", self.write_json(data))[0], 1)
        self.assertEqual(self.run_cli("--id", "../bad")[0], 1)
        self.assertEqual(self.run_cli(token="")[0], 1)
        self.assertEqual(self.requests, [])

    def test_preflight_contract_limits_never_post(self):
        def row(index=0, **changes):
            return dict(
                {
                    "id": f"r{index}",
                    "text": "x",
                    "translation": "",
                    "startMs": index,
                    "endMs": index + 1,
                },
                **changes,
            )

        def section(rows=None, **changes):
            return dict(
                {
                    "id": "s",
                    "title": "Section",
                    "sentences": rows if rows is not None else [row()],
                },
                **changes,
            )

        invalid = [
            [section(id="x" * 65)],
            [section([row(id="x" * 65)])],
            [section([row(2), row(1)])],
            [section([row(endMs=604800001)])],
            [section([row(text="x" * 20001)])],
            [section([row(translation="x" * 20001)])],
            [section(title="x" * 501)],
            [section([row(n) for n in range(10001)])],
            [
                section([row(n) for n in range(10000)], id="a"),
                section([row(n) for n in range(10000)], id="b"),
                section(id="c"),
            ],
            [section([], id=f"s{n}") for n in range(501)],
            # Valid field sizes, but UTF-8 serialized body exceeds 2 MiB.
            [section([row(n, text="你" * 20000) for n in range(36)])],
        ]
        for number, sections in enumerate(invalid):
            with self.subTest(case=number):
                code, _, _ = self.run_cli(
                    "--manifest", self.write_json({"sections": sections})
                )
                self.assertEqual(code, 1)
                self.assertEqual(self.requests, [])
        for args in (("--title", "x" * 501), ("--id", "x" * 65)):
            self.assertEqual(self.run_cli(*args)[0], 1)
            self.assertEqual(self.requests, [])

    def test_contract_boundaries_accepted(self):
        self.assertEqual(upload.identifier("x" * 64), "x" * 64)
        row = {
            "id": "r",
            "text": "x" * 20000,
            "translation": "你" * 20000,
            "startMs": 0,
            "endMs": 604800000,
        }
        normalized = upload.normalize_sections(
            [{"id": "s", "title": "x" * 500, "sentences": [row]}], "m"
        )
        self.assertEqual(normalized[0]["sentences"][0], row)
        rows = [dict(row, id=f"r{n}", text="x", translation="") for n in range(10000)]
        self.assertEqual(
            sum(
                len(s["sentences"])
                for s in upload.normalize_sections(
                    [{"id": "a", "sentences": rows}, {"id": "b", "sentences": rows}],
                    "m",
                )
            ),
            20000,
        )
        self.assertEqual(
            len(
                upload.normalize_sections(
                    [{"id": f"s{n}", "sentences": []} for n in range(500)], "m"
                )
            ),
            500,
        )
        self.assertEqual(self.run_cli("--title", "x" * 500, "--id", "x" * 64)[0], 0)

    def test_http_localhost_pinned_without_dns_and_warning(self):
        url = self.url.replace("127.0.0.1", "localhost")
        self.assertEqual(upload.server_url(url, True).hostname, "127.0.0.1")
        import socket

        original = socket.getaddrinfo
        hosts = []

        def resolve(host, *args, **kwargs):
            hosts.append(host)
            self.assertEqual(host, "127.0.0.1")
            return original(host, *args, **kwargs)

        with patch("socket.getaddrinfo", side_effect=resolve):
            code, _, err = self.run_cli("--server", url)
        self.assertEqual(code, 0, err)
        self.assertEqual(hosts, ["127.0.0.1", "127.0.0.1"])
        self.assertIn("WARNING: insecure HTTP for local development only", err)

    def test_redirects_and_server_errors(self):
        for method, status in [
            ("POST", 302),
            ("POST", 500),
            ("PUT", 307),
            ("PUT", 503),
        ]:
            with self.subTest(method=method, status=status):
                self.requests.clear()
                self.status = {method: status}
                code, out, err = self.run_cli()
                self.assertEqual(code, 1)
                self.assertNotIn("success", out)
                self.assertIn(f"HTTP {status}", err)
                self.assertEqual(len(self.requests), 1 if method == "POST" else 2)


if __name__ == "__main__":
    unittest.main()
