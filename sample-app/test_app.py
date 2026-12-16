"""Unit tests for the CloudLab web app (Python standard library only).

Run from the repository root:
    python3 -m unittest discover -s sample-app -v

The CI/CD pipeline (scripts/11-cicd-pipeline.sh and the GitHub Actions
workflow) runs these tests before any image is built.
"""
import json
import threading
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import app


class WebAppTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # start the real request handler on a free port in a background thread
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), app.Handler)
        cls.base = f"http://127.0.0.1:{cls.server.server_port}"
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()

    def get(self, path):
        with urllib.request.urlopen(self.base + path, timeout=5) as resp:
            return resp.status, resp.headers.get("Content-Type", ""), resp.read().decode()

    def test_health_endpoint(self):
        status, ctype, body = self.get("/health")
        self.assertEqual(status, 200)
        self.assertIn("application/json", ctype)
        self.assertEqual(json.loads(body), {"status": "ok"})

    def test_info_endpoint_has_all_fields(self):
        status, _, body = self.get("/api/info")
        self.assertEqual(status, 200)
        data = json.loads(body)
        self.assertEqual(data["app"], "cloudlab-webapp")
        self.assertEqual(data["version"], app.VERSION)
        for key in ("hostname", "started_utc", "python"):
            self.assertTrue(data[key], f"{key} is empty")

    def test_home_page_shows_version(self):
        status, ctype, body = self.get("/")
        self.assertEqual(status, 200)
        self.assertIn("text/html", ctype)
        self.assertIn(f"version {app.VERSION}", body)

    def test_unknown_path_returns_404(self):
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            self.get("/does-not-exist")
        self.assertEqual(ctx.exception.code, 404)


if __name__ == "__main__":
    unittest.main()
