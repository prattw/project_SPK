"""Library and citation links should open the file stored on this computer."""

from __future__ import annotations

from app.citations import build_citation
from app.downloads import document_link_url


def test_document_link_prefers_the_local_file(monkeypatch):
    monkeypatch.setattr("app.downloads.resolve_data_file", lambda source: object())
    url = document_link_url("UFC 4-010-01", "UFC_4-010-01.pdf")
    assert url == "/download/UFC_4-010-01.pdf"


def test_citation_keeps_the_cited_passage(monkeypatch):
    monkeypatch.setattr("app.downloads.resolve_data_file", lambda source: object())
    citation = build_citation(
        source="UFC_4-010-01.pdf",
        doc_number="UFC 4-010-01",
        page_start=29,
        passage="Antiterrorism standards for buildings.",
    )
    assert citation["url"] == "/download/UFC_4-010-01.pdf"
    assert citation["page"] == 29
    assert citation["passage"] == "Antiterrorism standards for buildings."
