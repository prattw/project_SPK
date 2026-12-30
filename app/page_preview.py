"""Render one PDF page so the sidebar can show the cited passage."""

from __future__ import annotations

import re

import pymupdf

from app.downloads import resolve_stored_document


def _snippet_candidates(passage: str) -> list[str]:
    text = re.sub(r"\s+", " ", passage or "").strip()
    if len(text) < 12:
        return []
    candidates = []
    for length in (180, 90, 48, 28):
        snippet = text[:length].strip(" .;,:")
        if len(snippet) >= 12 and snippet not in candidates:
            candidates.append(snippet)
    return candidates


def render_pdf_page(source: str, page: int = 1, passage: str = "", hint: str = "") -> tuple[bytes, int]:
    """Return a PNG of one PDF page and the document's page count."""
    path = resolve_stored_document(source, hint)
    if not path or path.suffix.lower() != ".pdf":
        raise FileNotFoundError(source)

    doc = pymupdf.open(path)
    try:
        page_count = doc.page_count
        if page_count < 1:
            raise FileNotFoundError(source)
        index = min(max(page, 1), page_count) - 1
        pdf_page = doc[index]
        for snippet in _snippet_candidates(passage):
            rects = pdf_page.search_for(snippet)
            if not rects:
                continue
            for rect in rects[:6]:
                pdf_page.add_highlight_annot(rect)
            break
        pixmap = pdf_page.get_pixmap(matrix=pymupdf.Matrix(1.8, 1.8), annots=True, alpha=False)
        return pixmap.tobytes("png"), page_count
    finally:
        doc.close()
