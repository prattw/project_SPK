"""Resolve indexed document files on disk and build download / link URLs."""

from __future__ import annotations

import mimetypes
import os
import re
from pathlib import Path
from urllib.parse import quote

from app.config import settings
from app.usace_dates import load_official_publications, official_fields

_FILE_INDEX: dict[str, list[Path]] | None = None
_FILE_INDEX_ROOT: str | None = None
_STEM_INDEX: dict[str, list[Path]] | None = None
_NUMBER_INDEX: dict[str, list[Path]] | None = None


def clear_file_index() -> None:
    global _FILE_INDEX, _FILE_INDEX_ROOT, _STEM_INDEX, _NUMBER_INDEX
    _FILE_INDEX = None
    _FILE_INDEX_ROOT = None
    _STEM_INDEX = None
    _NUMBER_INDEX = None


def _norm(value: str) -> str:
    return re.sub(r"[^a-z0-9]", "", (value or "").lower())


def _env_library_value() -> str:
    raw = os.environ.get("MOLI_LIBRARY") or os.environ.get("LIBRARY_DIRS") or ""
    if raw.strip():
        return raw
    env_path = Path(__file__).resolve().parent.parent / ".env"
    if not env_path.is_file():
        return ""
    try:
        lines = env_path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return ""
    for line in lines:
        stripped = line.strip()
        if stripped.startswith("MOLI_LIBRARY=") or stripped.startswith("LIBRARY_DIRS="):
            return stripped.split("=", 1)[1].strip().strip('"').strip("'")
    return ""


def _split_library_paths(raw: str) -> list[str]:
    """Split library folders without breaking a Windows drive letter."""
    parts: list[str] = []
    for chunk in re.split(r";", raw or ""):
        chunk = chunk.strip().strip('"')
        if not chunk:
            continue
        if os.name == "nt":
            parts.append(chunk)
            continue
        parts.extend(piece.strip().strip('"') for piece in chunk.split(":") if piece.strip())
    return parts


def library_roots() -> list[Path]:
    """Folders that may hold indexed library files.

    Bulk ingest reads the Master Library in place, so those PDFs often live
    outside DATA_DIR. Downloads have to look in both places.
    """
    roots: list[Path] = [settings.data_path]
    for part in _split_library_paths(_env_library_value()):
        roots.append(Path(part).expanduser())

    roots.append(settings.data_path.parent / "DOCUMENTS for RAG")
    home = Path.home()
    for documents in (
        home / "Documents",
        home / "OneDrive" / "Documents",
    ):
        roots.append(documents / "Master Library")
        roots.append(documents / "Textbooks")

    users = Path("/mnt/c/Users")
    if users.is_dir():
        for user_dir in users.iterdir():
            if not user_dir.is_dir() or user_dir.name.startswith("."):
                continue
            for documents in (
                user_dir / "Documents",
                user_dir / "OneDrive" / "Documents",
            ):
                roots.append(documents / "Master Library")
                roots.append(documents / "Textbooks")

    unique: list[Path] = []
    seen: set[str] = set()
    for root in roots:
        key = str(root)
        if key in seen:
            continue
        seen.add(key)
        unique.append(root)
    return unique


def _index_roots(roots: list[Path]) -> dict[str, list[Path]]:
    index: dict[str, list[Path]] = {}
    for root in roots:
        if not root.is_dir():
            continue
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = [name for name in dirnames if not name.startswith(".")]
            for name in filenames:
                if name.startswith("."):
                    continue
                index.setdefault(name.lower(), []).append(Path(dirpath) / name)
    return index


def _file_index() -> dict[str, list[Path]]:
    """Map lowercase filenames to matching files in the data and library folders."""
    global _FILE_INDEX, _FILE_INDEX_ROOT
    roots = library_roots()
    root_key = "|".join(str(root) for root in roots)
    if _FILE_INDEX is not None and _FILE_INDEX_ROOT == root_key:
        return _FILE_INDEX

    _FILE_INDEX = _index_roots(roots)
    _FILE_INDEX_ROOT = root_key
    global _STEM_INDEX, _NUMBER_INDEX
    _STEM_INDEX = None
    _NUMBER_INDEX = None
    return _FILE_INDEX


def _stem_index() -> dict[str, list[Path]]:
    global _STEM_INDEX
    if _STEM_INDEX is not None:
        return _STEM_INDEX
    index: dict[str, list[Path]] = {}
    for paths in _file_index().values():
        for path in paths:
            for key in {_norm(path.name), _norm(path.stem)}:
                if key:
                    index.setdefault(key, []).append(path)
    _STEM_INDEX = index
    return index


def _number_index() -> dict[str, list[Path]]:
    global _NUMBER_INDEX
    if _NUMBER_INDEX is not None:
        return _NUMBER_INDEX
    from app.doc_metadata import infer_doc_metadata

    index: dict[str, list[Path]] = {}
    for paths in _file_index().values():
        for path in paths:
            doc_number = infer_doc_metadata(path.name).get("doc_number") or ""
            key = _norm(doc_number)
            if key:
                index.setdefault(key, []).append(path)
    _NUMBER_INDEX = index
    return index


def download_url(source: str) -> str:
    safe = Path(source).name
    return f"/download/{quote(safe, safe='')}"


def _pick_candidate(candidates: list[Path]) -> Path | None:
    if not candidates:
        return None
    if len(candidates) == 1:
        return candidates[0]
    return sorted(candidates, key=lambda p: (len(p.parts), -p.stat().st_mtime))[0]


def resolve_data_file(source: str) -> Path | None:
    """Locate an indexed file under the data directory by its source name."""
    if not source:
        return None

    safe = Path(source).name
    if not safe:
        return None

    index = _file_index()
    found = _pick_candidate(list(index.get(safe.lower(), [])))
    if found:
        return found

    # Catalog labels and disk names often differ only by spaces, underscores, or case.
    needle = _norm(safe)
    if not needle:
        return None
    normalized: list[Path] = []
    for name, paths in index.items():
        if _norm(name) == needle:
            normalized.extend(paths)
    return _pick_candidate(normalized)


def resolve_library_document(query: str, hint: str = "") -> Path | None:
    """Find a library file from a document label, filename, or nearby title."""
    needle = (query or "").strip()
    context = f"{needle} {hint or ''}".strip()
    if not needle and not context:
        return None

    direct = resolve_data_file(needle)
    if direct:
        return direct

    files = [path for paths in _file_index().values() for path in paths]
    if not files:
        return None

    hint_norms = {_norm(needle), _norm(Path(needle).stem)}
    for token in re.split(r"[,;]", hint or ""):
        token = token.strip()
        if not token:
            continue
        lowered = token.lower()
        if lowered.startswith("published") or lowered.startswith("updated"):
            continue
        hint_norms.add(_norm(token))
        hint_norms.add(_norm(Path(token).stem))
    hint_norms.discard("")

    stem_index = _stem_index()
    stem_hits: list[Path] = []
    seen_hits: set[str] = set()
    for key in hint_norms:
        for path in stem_index.get(key, []):
            marker = str(path)
            if marker not in seen_hits:
                seen_hits.add(marker)
                stem_hits.append(path)
    if len(stem_hits) == 1:
        return stem_hits[0]
    if len(stem_hits) > 1:
        return sorted(stem_hits, key=lambda p: (len(p.parts), -p.stat().st_mtime))[0]

    query_stem = Path(needle).stem if Path(needle).suffix else needle
    query_norm = _norm(query_stem) or _norm(needle)
    number_hits: list[Path] = []
    if query_norm:
        number_hits.extend(_number_index().get(query_norm, []))
        if not number_hits and len(query_norm) >= 6:
            for path in files:
                if query_norm in _norm(path.stem):
                    number_hits.append(path)
    if len(number_hits) == 1:
        return number_hits[0]
    if len(number_hits) > 1:
        hinted = [
            path
            for path in number_hits
            if any(part and part in _norm(path.stem) for part in hint_norms if len(part) >= 6)
        ]
        chosen = hinted or number_hits
        return sorted(chosen, key=lambda p: (len(p.parts), -p.stat().st_mtime))[0]
    return None


def resolve_stored_document(source: str, hint: str = "") -> Path | None:
    """Find a stored library or upload file from its indexed name or label."""
    return resolve_data_file(source) or resolve_library_document(source, hint)


def guess_media_type(path: Path) -> str:
    media_type, _ = mimetypes.guess_type(path.name)
    return media_type or "application/octet-stream"


def has_official_publication(
    doc_number: str | None,
    official_lookup: dict | None = None,
) -> bool:
    if not doc_number:
        return False
    table = official_lookup if official_lookup is not None else load_official_publications()
    return official_fields(doc_number, table) is not None


def document_link_url(
    doc_number: str | None,
    source: str | None = None,
    *,
    upload_origin: str | None = None,
    official_lookup: dict | None = None,
) -> str:
    """Return a local document link when the file is on this computer."""
    from app.citations import publication_url

    # Listing documents must stay fast. Do not walk the Master Library here.
    # The viewer resolves the file when someone opens the link.
    if source:
        return download_url(source)

    if upload_origin == "user" and source:
        return download_url(source)

    if doc_number and has_official_publication(doc_number, official_lookup):
        return publication_url(doc_number, source)

    return publication_url(doc_number, source)
