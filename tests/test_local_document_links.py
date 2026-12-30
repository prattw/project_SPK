"""Library and citation links should open the file stored on this computer."""

from __future__ import annotations

from app.citations import build_citation
from app.downloads import document_link_url


def test_document_link_prefers_the_local_file(monkeypatch):
    def fail_if_scanned(source):
        raise AssertionError("listing documents should not scan the library")

    monkeypatch.setattr("app.downloads.resolve_data_file", fail_if_scanned)
    url = document_link_url("UFC 4-010-01", "UFC_4-010-01.pdf")
    assert url == "/download/UFC_4-010-01.pdf"


def test_library_label_resolves_to_the_stored_file(tmp_path, monkeypatch):
    library = tmp_path / "Master Library"
    library.mkdir()
    target = library / "ARN43758-AR_1-10-000-WEB-1.pdf"
    target.write_bytes(b"%PDF-1.4")
    monkeypatch.setattr("app.downloads.settings.data_dir", str(tmp_path))
    from app.downloads import clear_file_index, resolve_library_document

    clear_file_index()
    found = resolve_library_document(
        "AR 1-10-000",
        "AR 1-10-000, Arn43758-ar 1-10-000-web-1, published: —",
    )
    assert found == target


def test_download_finds_a_file_indexed_from_the_master_library(tmp_path, monkeypatch):
    data_dir = tmp_path / "data_local"
    data_dir.mkdir()
    library = tmp_path / "Master Library"
    library.mkdir()
    target = library / "ER 690-1-1213_Administrative Return Rights.pdf"
    target.write_bytes(b"%PDF-1.4")
    monkeypatch.setattr("app.downloads.settings.data_dir", str(data_dir))
    monkeypatch.setenv("MOLI_LIBRARY", str(library))
    from app.downloads import clear_file_index, resolve_data_file

    clear_file_index()
    assert resolve_data_file(target.name) == target


def test_far_filename_resolves_from_the_master_library(tmp_path, monkeypatch):
    data_dir = tmp_path / "data_local"
    data_dir.mkdir()
    library = tmp_path / "Master Library"
    library.mkdir()
    target = library / "FAR.pdf"
    target.write_bytes(b"%PDF-1.4")
    monkeypatch.setattr("app.downloads.settings.data_dir", str(data_dir))
    monkeypatch.setenv("MOLI_LIBRARY", str(library))
    from app.downloads import clear_file_index, resolve_stored_document

    clear_file_index()
    assert resolve_stored_document("FAR.pdf", "FAR, Page 1235") == target


def test_army_regulation_catalog_row_resolves_to_the_local_file(tmp_path, monkeypatch):
    data_dir = tmp_path / "data_local"
    data_dir.mkdir()
    library = tmp_path / "Master Library"
    library.mkdir()
    target = library / "Arn36891-ar 25-51-000-web-3.pdf"
    target.write_bytes(b"%PDF-1.4")
    monkeypatch.setattr("app.downloads.settings.data_dir", str(data_dir))
    monkeypatch.setenv("MOLI_LIBRARY", str(library))
    from app.downloads import clear_file_index, resolve_stored_document

    clear_file_index()
    found = resolve_stored_document(
        "AR 25-51-000",
        "AR 25-51-000, Arn36891-ar 25-51-000-web-3, published: —",
    )
    assert found == target


def test_windows_library_path_keeps_the_drive_letter(monkeypatch):
    from app.downloads import _split_library_paths

    monkeypatch.setattr("app.downloads.os.name", "nt")
    assert _split_library_paths(r"C:\Users\CYRUS\Documents\Master Library") == [
        r"C:\Users\CYRUS\Documents\Master Library"
    ]


def test_catalog_name_resolves_when_the_disk_name_uses_spaces(tmp_path, monkeypatch):
    data_dir = tmp_path / "data_local"
    data_dir.mkdir()
    library = tmp_path / "Master Library"
    library.mkdir()
    target = library / "Arn21980 R601 2 FINAL.pdf"
    target.write_bytes(b"%PDF-1.4")
    monkeypatch.setattr("app.downloads.settings.data_dir", str(data_dir))
    monkeypatch.setenv("MOLI_LIBRARY", str(library))
    from app.downloads import clear_file_index, resolve_stored_document

    clear_file_index()
    found = resolve_stored_document(
        "ARN21980_R601_2_FINAL.pdf",
        "ARN21980_R601_2_FINAL.pdf, Arn21980 R601 2 FINAL, published: —",
    )
    assert found == target


def test_word_document_page_renders_in_the_sidebar(tmp_path, monkeypatch):
    from docx import Document

    data_dir = tmp_path / "data_local"
    data_dir.mkdir()
    library = tmp_path / "Master Library"
    library.mkdir()
    target = library / "Basis of Estimate (NWW Example).docx"
    document = Document()
    document.add_paragraph("Basis of estimate example for the NWW district.")
    document.save(target)
    monkeypatch.setattr("app.downloads.settings.data_dir", str(data_dir))
    monkeypatch.setenv("MOLI_LIBRARY", str(library))
    from app.downloads import clear_file_index
    from app.page_preview import render_pdf_page

    clear_file_index()
    image, page_count = render_pdf_page(
        "Basis of Estimate (NWW Example).docx",
        1,
        "",
        "Basis of Estimate (NWW Example)",
    )
    assert page_count >= 1
    assert image.startswith(b"\xff\xd8")


def test_cited_page_renders_from_the_source_pdf(tmp_path, monkeypatch):
    import pymupdf

    data_dir = tmp_path / "data_local"
    data_dir.mkdir()
    library = tmp_path / "Master Library"
    library.mkdir()
    target = library / "FAR.pdf"
    doc = pymupdf.open()
    page = doc.new_page()
    page.insert_text((72, 72), "The contracting officer may issue a change order.")
    doc.save(target)
    doc.close()
    monkeypatch.setattr("app.downloads.settings.data_dir", str(data_dir))
    monkeypatch.setenv("MOLI_LIBRARY", str(library))
    from app.downloads import clear_file_index
    from app.page_preview import render_pdf_page

    clear_file_index()
    png, page_count = render_pdf_page(
        "FAR.pdf",
        1,
        "The contracting officer may issue a change order.",
        "FAR, Page 1",
    )
    assert page_count == 1
    assert png.startswith(b"\xff\xd8")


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
