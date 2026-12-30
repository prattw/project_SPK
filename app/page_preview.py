"""Render one PDF page so the sidebar can show the cited passage."""

from __future__ import annotations

import re
import threading
from collections import OrderedDict
from pathlib import Path

import pymupdf

from app.downloads import resolve_stored_document

_LOCK = threading.Lock()
_OPEN_DOCS: OrderedDict[str, pymupdf.Document] = OrderedDict()
_OPEN_LIMIT = 3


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


def _open_pdf(path: Path) -> pymupdf.Document:
    key = str(path)
    doc = _OPEN_DOCS.get(key)
    if doc is not None:
        _OPEN_DOCS.move_to_end(key)
        return doc
    doc = pymupdf.open(path)
    _OPEN_DOCS[key] = doc
    while len(_OPEN_DOCS) > _OPEN_LIMIT:
        _old_key, old_doc = _OPEN_DOCS.popitem(last=False)
        old_doc.close()
    return doc


def render_pdf_page(source: str, page: int = 1, passage: str = "", hint: str = "") -> tuple[bytes, int]:
    """Return a JPEG of one PDF page and the document's page count."""
    path = resolve_stored_document(source, hint)
    if not path or path.suffix.lower() != ".pdf":
        raise FileNotFoundError(source)

    with _LOCK:
        doc = _open_pdf(path)
        page_count = doc.page_count
        if page_count < 1:
            raise FileNotFoundError(source)
        index = min(max(page, 1), page_count) - 1
        pdf_page = doc[index]
        highlights = []
        for snippet in _snippet_candidates(passage):
            rects = pdf_page.search_for(snippet)
            if not rects:
                continue
            for rect in rects[:6]:
                annot = pdf_page.add_highlight_annot(rect)
                if annot is not None:
                    highlights.append(annot)
            break
        try:
            # The sidebar is about one third of the window, so a modest scale is enough.
            pixmap = pdf_page.get_pixmap(matrix=pymupdf.Matrix(1.25, 1.25), annots=True, alpha=False)
            return pixmap.tobytes("jpeg", jpg_quality=78), page_count
        finally:
            for annot in highlights:
                pdf_page.delete_annot(annot)
