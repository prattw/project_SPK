import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient

from app.embeddings import embed_query, embed_texts
from app.llm import generate_general_answer, ocr_image_bytes
from app.main import app


class RetirementTests(unittest.TestCase):
    def test_only_liveness_remains(self):
        with tempfile.TemporaryDirectory() as temp:
            data = Path(temp) / "data"
            index = Path(temp) / "chroma"
            usage = Path(temp) / "usage.db"
            with patch.dict(
                os.environ,
                {"DATA_DIR": str(data), "CHROMA_PERSIST_DIR": str(index), "USAGE_DB_PATH": str(usage)},
            ), TestClient(app) as client:
                status = client.get("/health")
                self.assertEqual(status.status_code, 200)
                self.assertEqual(status.json(), {"status": "retired"})
                self.assertEqual(client.head("/health").status_code, 200)
                for method, path in (
                    ("GET", "/"),
                    ("GET", "/docs"),
                    ("GET", "/redoc"),
                    ("GET", "/openapi.json"),
                    ("GET", "/static/app.js"),
                    ("GET", "/files"),
                    ("GET", "/download/example.pdf"),
                    ("GET", "/admin/library/incoming"),
                    ("POST", "/login"),
                    ("POST", "/query"),
                    ("POST", "/upload"),
                    ("POST", "/reset"),
                    ("POST", "/health"),
                    ("DELETE", "/files/example.pdf"),
                    ("OPTIONS", "/query"),
                ):
                    with self.subTest(method=method, path=path):
                        response = client.request(method, path)
                        self.assertEqual(response.status_code, 410)
                        self.assertEqual(response.headers["cache-control"], "no-store")
            self.assertEqual(list(Path(temp).iterdir()), [])

    def test_model_providers_remain_disabled_with_credentials(self):
        with patch.dict(os.environ, {"OPENAI_API_KEY": "unused", "VOYAGE_API_KEY": "unused"}):
            with self.assertRaisesRegex(RuntimeError, "chat is disabled"):
                generate_general_answer("Example")
            with self.assertRaisesRegex(RuntimeError, "embeddings are disabled"):
                embed_texts(["Example"])
            with self.assertRaisesRegex(RuntimeError, "embeddings are disabled"):
                embed_query("Example")
            self.assertEqual(embed_texts([]), [])
            self.assertEqual(ocr_image_bytes(b"example"), "")
