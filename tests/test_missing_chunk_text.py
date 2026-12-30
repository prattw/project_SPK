"""A retrieved passage with no text must not crash the answer."""

from __future__ import annotations

from app.context_budget import pack_chunks_for_llm
from app.rag import RAGService


def test_merge_skips_a_passage_with_no_text():
    merged = RAGService._merge_chunks(
        [
            {"source": "UFC_4-010-01.pdf", "page_start": 12, "text": None},
            {
                "source": "UFC_4-010-01.pdf",
                "page_start": 13,
                "text": "Antiterrorism and force protection standards for buildings.",
            },
        ],
        limit=5,
    )
    assert len(merged) == 1
    assert merged[0]["page_start"] == 13


def test_semantic_search_skips_a_hit_with_no_text(monkeypatch, tmp_path):
    from app.config import settings
    from app import rag as rag_module

    monkeypatch.setattr(settings, "chroma_persist_dir", str(tmp_path / "chroma"))
    monkeypatch.setattr(rag_module, "embed_query", lambda _text: [0.1, 0.2, 0.3])

    class _Collection:
        def query(self, **_kwargs):
            return {
                "documents": [[None, "UFC 4-010-01 covers antiterrorism for buildings."]],
                "metadatas": [[
                    {"source": "UFC.pdf", "page_start": 1},
                    {"source": "UFC.pdf", "page_start": 2},
                ]],
                "distances": [[0.1, 0.2]],
            }

    service = RAGService.__new__(RAGService)
    service._collection = _Collection()
    hits = RAGService._semantic_search(service, "antiterrorism", 2)
    assert len(hits) == 1
    assert hits[0]["page_start"] == 2
    assert "antiterrorism" in hits[0]["text"]


def test_semantic_search_survives_missing_metadata(monkeypatch):
    from app import rag as rag_module

    monkeypatch.setattr(rag_module, "embed_query", lambda _text: [0.1, 0.2, 0.3])

    class _Collection:
        def query(self, **_kwargs):
            return {
                "documents": [["Force protection guidance for buildings."]],
                "metadatas": None,
                "distances": None,
            }

    service = RAGService.__new__(RAGService)
    service._collection = _Collection()
    hits = RAGService._semantic_search(service, "antiterrorism", 1)
    assert len(hits) == 1
    assert hits[0]["source"] == "unknown"


def test_pack_accepts_a_passage_with_no_text():
    context, selected, _warnings = pack_chunks_for_llm(
        [
            {"source": "UFC_4-010-01.pdf", "page_start": 12, "text": None, "score": 0.9},
            {
                "source": "UFC_4-010-01.pdf",
                "page_start": 13,
                "text": "Antiterrorism and force protection standards for buildings.",
                "score": 0.8,
            },
        ],
        char_budget=4000,
    )
    assert selected
    assert "force protection" in context
