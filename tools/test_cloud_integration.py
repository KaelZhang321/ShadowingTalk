"""Real uploader -> cloud service -> offline byte integrity integration check.

Run: python3 -m unittest discover -s tools -p test_cloud_integration.py -v
Uses only generated silence and original text, temporary ports/files and test tokens.
"""

import hashlib
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.error
import urllib.request
import wave


ROOT = Path(__file__).resolve().parents[1]


class CloudIntegrationTests(unittest.TestCase):
    def test_upload_and_offline_download(self):
        with tempfile.TemporaryDirectory(prefix="shadow-cloud-integration-") as tmp:
            root = Path(tmp).resolve()
            with socket.socket() as sock:
                sock.bind(("127.0.0.1", 0))
                port = sock.getsockname()[1]
            base = f"http://127.0.0.1:{port}"
            token = "integration-only-" + "x" * 40
            env = dict(os.environ, SHADOW_CLOUD_TOKEN=token)
            headers = {"Authorization": f"Bearer {token}"}
            audio = root / "silence.wav"
            with wave.open(str(audio), "wb") as wav:
                wav.setnchannels(1)
                wav.setsampwidth(2)
                wav.setframerate(16000)
                wav.writeframes(b"\0\0" * 32000)
            subtitles = root / "original.srt"
            subtitles.write_text(
                "1\n00:00:00,000 --> 00:00:00,900\nA quiet start helps me focus.\n\n"
                "2\n00:00:01,000 --> 00:00:02,000\nI can keep learning away from home.\n",
                encoding="utf-8",
            )
            with (root / "server.log").open("w+") as log:
                proc = subprocess.Popen(
                    [
                        sys.executable,
                        str(ROOT / "server/cloud_library.py"),
                        "--host",
                        "127.0.0.1",
                        "--port",
                        str(port),
                        "--data-dir",
                        str(root / "store"),
                    ],
                    env=env,
                    stdout=log,
                    stderr=subprocess.STDOUT,
                )
                try:
                    ready = False
                    for _ in range(60):
                        if proc.poll() is not None:
                            break
                        try:
                            request = urllib.request.Request(
                                base + "/api/cloud/v1/health", headers=headers
                            )
                            with urllib.request.urlopen(request, timeout=1) as response:
                                ready = response.status == 200
                            if ready:
                                break
                        except (OSError, urllib.error.URLError):
                            time.sleep(0.1)
                    log.flush()
                    log.seek(0)
                    self.assertTrue(ready, log.read())
                    upload = subprocess.run(
                        [
                            sys.executable,
                            str(ROOT / "tools/cloud_upload.py"),
                            "--server",
                            base,
                            "--allow-insecure-local",
                            "--media",
                            str(audio),
                            "--subtitles",
                            str(subtitles),
                            "--title",
                            "Original offline fixture",
                            "--id",
                            "integration-fixture",
                        ],
                        env=env,
                        capture_output=True,
                        text=True,
                        timeout=30,
                    )
                    self.assertEqual(
                        upload.returncode, 0, upload.stdout + upload.stderr
                    )
                    self.assertNotIn(token, upload.stdout + upload.stderr)

                    def get(path, extra=None):
                        req = urllib.request.Request(
                            base + path, headers={**headers, **(extra or {})}
                        )
                        with urllib.request.urlopen(req, timeout=5) as response:
                            return response.status, response.read()

                    _, raw = get("/api/cloud/v1/materials")
                    items = json.loads(raw)["items"]
                    self.assertEqual(
                        [item["id"] for item in items], ["integration-fixture"]
                    )
                    manifest = items[0]
                    self.assertEqual(len(manifest["sections"][0]["sentences"]), 2)
                    media_path = "/api/cloud/v1/materials/integration-fixture/media"
                    status, downloaded = get(media_path)
                    self.assertEqual(status, 200)
                    self.assertEqual(downloaded, audio.read_bytes())
                    self.assertEqual(
                        hashlib.sha256(downloaded).hexdigest(),
                        manifest["media"]["sha256"],
                    )
                    status, part = get(media_path, {"Range": "bytes=0-43"})
                    self.assertEqual(status, 206)
                    self.assertEqual(part, downloaded[:44])
                    offline = root / "phone-offline.wav"
                    offline.write_bytes(downloaded)
                    # Stop the cloud process: local content must still be independently readable.
                    proc.terminate()
                    proc.wait(timeout=5)
                    with wave.open(str(offline), "rb") as wav:
                        self.assertEqual(wav.getnframes(), 32000)
                    self.assertEqual(
                        manifest["sections"][0]["sentences"][1]["endMs"], 2000
                    )
                finally:
                    if proc.poll() is None:
                        proc.terminate()
                        try:
                            proc.wait(timeout=5)
                        except subprocess.TimeoutExpired:
                            proc.kill()
                            proc.wait(timeout=5)


if __name__ == "__main__":
    unittest.main()
