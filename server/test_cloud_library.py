import http.client
import json
import socket
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import patch

from server.cloud_library import CloudServer, Library, PREFIX


TOKEN = "test-token-" + "a" * 40
DOC = {
    "id": "lesson_1",
    "title": "Lesson",
    "sections": [
        {
            "id": "part1",
            "title": "Part",
            "sentences": [
                {
                    "id": "s1",
                    "text": "Hello",
                    "translation": "",
                    "startMs": 0,
                    "endMs": 1000,
                }
            ],
        }
    ],
}


class CloudLibraryTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(
            dir=str(Path(tempfile.gettempdir()).resolve())
        )
        self.start()

    def start(self):
        self.library = Library(
            self.temp.name, max_media_bytes=100, max_storage_bytes=20000
        )
        self.server = CloudServer(("127.0.0.1", 0), self.library, TOKEN)
        self.thread = threading.Thread(target=self.server.serve_forever)
        self.thread.start()

    def stop(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def tearDown(self):
        self.stop()
        self.temp.cleanup()

    def request(self, method, route, body=None, headers=None, token=TOKEN):
        h = {"Authorization": "Bearer " + token} if token is not None else {}
        if isinstance(body, dict):
            body = json.dumps(body).encode()
            h["Content-Type"] = "application/json"
        h.update(headers or {})
        connection = http.client.HTTPConnection(*self.server.server_address, timeout=3)
        connection.request(method, route, body, h)
        response = connection.getresponse()
        result = response.status, dict(response.getheaders()), response.read()
        connection.close()
        return result

    def api(self, method, route="", body=None, **kwargs):
        status, headers, raw = self.request(method, PREFIX + route, body, **kwargs)
        return status, json.loads(raw) if raw else None

    def create(self):
        status, item = self.api("POST", "/materials", DOC)
        self.assertEqual(status, 200)
        return item

    def upload(self, body=b"abcdefghij"):
        return self.api(
            "PUT",
            "/materials/lesson_1/media",
            body,
            headers={"Content-Type": "video/mp4"},
        )

    def test_auth_namespace_health(self):
        for token in (None, "wrong"):
            self.assertEqual(self.api("GET", "/health", token=token)[0], 401)
        self.assertEqual(
            self.api("GET", "/health"), (200, {"version": "1", "status": "ok"})
        )
        for route in ("/api/health", "/api/srs", "/api/cloud/v10/health"):
            self.assertEqual(self.request("GET", route)[0], 404)
        self.assertNotIn(
            "Access-Control-Allow-Origin", self.request("GET", PREFIX + "/health")[1]
        )

    def test_validation_draft_and_traversal(self):
        self.assertEqual(self.create()["version"], 1)
        self.assertEqual(self.api("GET", "/materials")[1], {"items": []})
        self.assertEqual(self.api("GET", "/materials/lesson_1")[0], 200)
        for key in ("../escape", "%2e%2e", "汉字", "a" * 65):
            self.assertEqual(self.api("POST", "/materials", dict(DOC, id=key))[0], 400)
        bad = json.loads(json.dumps(DOC))
        bad["sections"][0]["sentences"][0]["startMs"] = True
        self.assertEqual(self.api("POST", "/materials", bad)[0], 400)
        self.assertEqual(self.api("POST", "/materials", dict(DOC, title=""))[0], 400)

    def test_upload_ranges_versions_restart(self):
        self.create()
        status, uploaded = self.upload()
        self.assertEqual(status, 200)
        self.assertEqual(uploaded["version"], 2)
        self.assertEqual(uploaded["media"]["bytes"], 10)
        self.assertEqual(len(self.api("GET", "/materials")[1]["items"]), 1)
        route = PREFIX + "/materials/lesson_1/media"
        self.assertEqual(self.request("GET", route)[2], b"abcdefghij")
        for requested, expected in [
            ("bytes=2-4", b"cde"),
            ("bytes=-3", b"hij"),
            ("bytes=7-", b"hij"),
        ]:
            status, headers, body = self.request(
                "GET", route, headers={"Range": requested}
            )
            self.assertEqual((status, body), (206, expected))
            self.assertEqual(int(headers["Content-Length"]), len(expected))
        for requested in ("bytes=99-", "bytes=4-2", "bytes=0-1,3-4", "bytes=-0"):
            self.assertEqual(
                self.request("GET", route, headers={"Range": requested})[0], 416
            )
        self.assertEqual(self.request("HEAD", route)[2], b"")
        _, edited = self.api("POST", "/materials", dict(DOC, title="Edited"))
        self.assertEqual(edited["media"], uploaded["media"])
        self.assertEqual(edited["version"], 3)
        self.assertEqual(self.upload(b"replacement")[1]["version"], 4)
        self.stop()
        self.start()
        self.assertEqual(self.api("GET", "/materials/lesson_1")[1]["version"], 4)
        self.assertEqual(self.request("GET", route)[2], b"replacement")

    def test_limits_types_and_missing_length(self):
        self.create()
        self.assertEqual(self.upload(b"x" * 101)[0], 413)
        self.assertEqual(
            self.api(
                "PUT",
                "/materials/lesson_1/media",
                b"x",
                headers={"Content-Type": "text/plain"},
            )[0],
            415,
        )
        self.library.max_storage_bytes = self.library.usage() + 2
        self.assertEqual(self.upload()[0], 507)
        self.library.max_storage_bytes = 20000
        connection = http.client.HTTPConnection(*self.server.server_address, timeout=3)
        connection.putrequest("PUT", PREFIX + "/materials/lesson_1/media")
        connection.putheader("Authorization", "Bearer " + TOKEN)
        connection.putheader("Content-Type", "video/mp4")
        connection.endheaders()
        response = connection.getresponse()
        self.assertEqual(response.status, 411)
        response.read()
        connection.close()
        self.assertEqual(
            self.api(
                "PUT",
                "/materials/lesson_1/media",
                b"x",
                headers={"Content-Type": "video/mp4", "Transfer-Encoding": "chunked"},
            )[0],
            400,
        )
        self.assertEqual(
            self.api(
                "POST",
                "/materials",
                b"{}",
                headers={
                    "Content-Type": "application/json",
                    "Content-Length": str(2 * 1024**2 + 1),
                },
            )[0],
            413,
        )

    def test_write_failure_preserves_old_data(self):
        self.create()
        _, original = self.upload()
        from server import cloud_library

        real_replace = cloud_library.os.replace

        def reject_manifest(source, destination):
            if Path(destination).name == "manifest.json":
                raise OSError("simulated disk failure")
            return real_replace(source, destination)

        with patch.object(cloud_library.os, "replace", side_effect=reject_manifest):
            self.assertEqual(self.upload(b"new")[0], 500)
            self.assertEqual(
                self.api("POST", "/materials", dict(DOC, title="new"))[0], 500
            )
        self.assertEqual(self.api("GET", "/materials/lesson_1")[1], original)
        self.assertEqual(
            self.request("GET", PREFIX + "/materials/lesson_1/media")[2], b"abcdefghij"
        )
        self.assertEqual(len(list(Path(self.temp.name).iterdir())), 2)

    def test_incomplete_upload_cleanup(self):
        self.create()
        sock = socket.create_connection(self.server.server_address, timeout=3)
        request = (
            f"PUT {PREFIX}/materials/lesson_1/media HTTP/1.1\r\nHost: localhost\r\n"
            f"Authorization: Bearer {TOKEN}\r\nContent-Type: video/mp4\r\n"
            "Content-Length: 10\r\n\r\nx"
        ).encode()
        sock.sendall(request)
        sock.shutdown(socket.SHUT_WR)
        response = b""
        while True:
            part = sock.recv(4096)
            if not part:
                break
            response += part
        sock.close()
        self.assertIn(b"400", response.split(b"\r\n")[0])
        self.assertEqual(len(list(Path(self.temp.name).iterdir())), 1)

    def test_corruption_and_symlink_fail_closed(self):
        self.create()
        Path(self.temp.name, "manifest.json").write_text("{bad")
        with self.assertRaises(ValueError):
            Library(self.temp.name)
        Path(self.temp.name, "link").symlink_to("/etc/passwd")
        with self.assertRaises(ValueError):
            Library(self.temp.name)
        with self.assertRaises(ValueError):
            CloudServer(("127.0.0.1", 0), self.library, "short")

    def test_slow_download_does_not_block_reads_or_replacement(self):
        from server.cloud_library import Handler

        self.create()
        self.upload()
        entered, release = threading.Event(), threading.Event()
        original = Handler.end_headers
        results = []

        def paused_headers(handler):
            if handler.command == "GET" and handler.path.endswith("/media"):
                entered.set()
                if not release.wait(5):
                    raise TimeoutError()
            return original(handler)

        def download():
            results.append(self.request("GET", PREFIX + "/materials/lesson_1/media"))

        with patch.object(Handler, "end_headers", paused_headers):
            worker = threading.Thread(target=download)
            worker.start()
            try:
                self.assertTrue(entered.wait(2))
                self.assertEqual(self.api("GET", "/health")[0], 200)
                self.assertEqual(self.api("GET", "/materials")[0], 200)
                self.assertEqual(self.upload(b"replacement")[0], 200)
                self.assertTrue(worker.is_alive())
            finally:
                release.set()
                worker.join(4)
        self.assertFalse(worker.is_alive())
        self.assertEqual(results[0][2], b"abcdefghij")
        self.assertEqual(
            self.request("GET", PREFIX + "/materials/lesson_1/media")[2], b"replacement"
        )

    def test_pending_upload_does_not_block_reads(self):
        self.create()
        # Wait for the real handler to enter upload with its writer lock held.
        from server.cloud_library import Handler

        entered, release = threading.Event(), threading.Event()
        original = Handler.upload

        def paused_upload(handler, item):
            entered.set()
            if not release.wait(5):
                raise TimeoutError()
            return original(handler, item)

        results = []
        with patch.object(Handler, "upload", paused_upload):
            worker = threading.Thread(target=lambda: results.append(self.upload()))
            worker.start()
            try:
                self.assertTrue(entered.wait(2))
                self.assertEqual(self.api("GET", "/health")[0], 200)
                self.assertEqual(self.api("GET", "/materials")[0], 200)
                self.assertEqual(self.api("GET", "/materials/lesson_1")[0], 200)
            finally:
                release.set()
                worker.join(4)
        self.assertFalse(worker.is_alive())
        self.assertEqual(results[0][0], 200)

    def test_empty_sections_private_files_and_bad_lengths(self):
        self.assertEqual(self.api("POST", "/materials", dict(DOC, sections=[]))[0], 200)
        self.assertEqual(self.upload()[0], 200)
        self.assertEqual(Path(self.temp.name).stat().st_mode & 0o777, 0o700)
        for path in Path(self.temp.name).iterdir():
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        for lengths in (["-1"], ["1", "2"]):
            connection = http.client.HTTPConnection(
                *self.server.server_address, timeout=3
            )
            connection.putrequest("PUT", PREFIX + "/materials/lesson_1/media")
            connection.putheader("Authorization", "Bearer " + TOKEN)
            connection.putheader("Content-Type", "video/mp4")
            for length in lengths:
                connection.putheader("Content-Length", length)
            connection.endheaders()
            response = connection.getresponse()
            self.assertEqual(response.status, 400)
            response.read()
            connection.close()


if __name__ == "__main__":
    unittest.main()
