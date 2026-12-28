"""Delete the 12 files that could not be indexed, then fully re-ingest the
regulation PDFs that hit the page or chunk caps.

Run this on the laptop, from the app folder, with the app stopped:

    cd ~/Deployment-Laptop
    source .venv/bin/activate
    python -u scripts/finish_library_ingest.py

The Master Library defaults to:
    /mnt/c/Users/CYRUS/Documents/Master Library
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

LIBRARY = Path(
    os.environ.get(
        "MOLI_LIBRARY",
        "/mnt/c/Users/CYRUS/Documents/Master Library",
    )
)

# Could not be opened. The user asked for these to be deleted.
DELETE_NAMES = [
    "PDT 101 Training Acronyms list.xlsx",
    "AwardModReport_041425.xlsx",
    "AwardModReport_052825.xlsx",
    "award_mod_report_0310205.xlsx",
    "award_mod_report_033125.xlsx",
    "awardmodreport_050525.xlsx",
    "awardmodreport_051225.xlsx",
    "awardmodreport_051925.xlsx",
    "ACWS DLA PADDS Transition Intro 18 Feb 2026 Final.pptx",
    "ACWS NEW Site Leads PADDS Wave Part 01 20260311 DRAFT.pptx",
    "DCMA Financial Responsibility Determination Training 20260604.pptx",
    "gone.pptx",
]

# Hit MAX_PDF_PAGES and/or the 6,000-chunk cap. These must be removed from
# the index and ingested again after the limits are raised.
CAPPED_NAMES = [
    "UFC_Complete_1-200-01_thru_3-220-20.pdf",
    "UFC_Complete_3-230-01_thru_3-340-02.pdf",
    "UFC_Complete_3-401-01_thru_3-810-01.pdf",
    "UFC_Complete_4-010-01_thru_4-159-03.pdf",
    "UFC_Complete_4-171-06N_thru_4-860-03.pdf",
    "usc05@119-88.pdf",
    "usc07@119-88.pdf",
    "usc10@119-88.pdf",
    "usc12@119-88.pdf",
    "usc15@119-88.pdf",
    "usc16@119-88.pdf",
    "usc18@119-88.pdf",
    "usc19@119-88.pdf",
    "usc20@119-88.pdf",
    "usc21@119-88.pdf",
    "usc22@119-88.pdf",
    "usc26@119-88.pdf",
    "usc29@119-88.pdf",
    "usc33@119-88.pdf",
    "usc38@119-88.pdf",
    "usc42_ch1to6A_Secs1to300mm-64@119-88.pdf",
    "usc42_ch7to7A_Secs301to1400v@119-88.pdf",
    "usc42_ch8to39_Secs1401to3259@119-88.pdf",
    "usc42_ch40to81_Secs3271to6892@119-88.pdf",
    "usc42_ch82to123_Secs6901to11851@119-88.pdf",
    "usc42_ch124to164_Secs11901to19404@119-88.pdf",
    "usc49@119-88.pdf",
    "usc50@119-88.pdf",
    "FAR.pdf",
    "2025-03 Archived FAR.pdf",
    "RFO.pdf",
    "Full RFO pdf_downloaded 6 Feb 2026.pdf",
    "Full RFO_effective date 16 Mar 2026.pdf",
    "[Compare Report] RFO ao 16 March 2026.pdf",
    "Full RFO effective 17 Apr 2026.pdf",
    "[Compare Report] Full RFO effective 17 Apr 2026.pdf",
]

LIMITS = {
    "MAX_PDF_PAGES": "10000",
    "MAX_CHUNKS_PER_FILE": "100000",
    "MAX_EXTRACT_CHARS_PER_FILE": "80000000",
    "MAX_OCR_PAGES": "10000",
}


def upsert_env(path: Path) -> None:
    lines = path.read_text(encoding="utf-8").splitlines() if path.exists() else []
    seen: set[str] = set()
    out: list[str] = []
    for line in lines:
        key = line.split("=", 1)[0] if "=" in line and not line.lstrip().startswith("#") else ""
        if key in LIMITS:
            out.append(f"{key}={LIMITS[key]}")
            seen.add(key)
        else:
            out.append(line)
    for key, value in LIMITS.items():
        if key not in seen:
            out.append(f"{key}={value}")
    path.write_text("\n".join(out) + "\n", encoding="utf-8")
    print(f"Updated limits in {path}")
    for key, value in LIMITS.items():
        print(f"  {key}={value}")


def find_named(root: Path, names: list[str]) -> dict[str, list[Path]]:
    wanted = set(names)
    found: dict[str, list[Path]] = {name: [] for name in names}
    for path in root.rglob("*"):
        if path.is_file() and path.name in wanted:
            found[path.name].append(path)
    return found


def app_is_running() -> bool:
    import urllib.request

    try:
        with urllib.request.urlopen("http://127.0.0.1:8000/health", timeout=1) as resp:
            return resp.status == 200
    except Exception:
        return False


def main() -> int:
    os.chdir(ROOT)
    if not LIBRARY.is_dir():
        print(f"Library folder not found: {LIBRARY}")
        return 1
    if app_is_running():
        print("Stop Moli Beans before running this. The index cannot be updated while the app is open.")
        return 1

    env_path = ROOT / ".env"
    upsert_env(env_path)

    # Import after the .env edit so this process sees the raised limits.
    from app.ingest import discover_documents, ingest_path
    from app.rag import get_rag

    print("\n== Deleting the 12 files that could not be indexed")
    found_bad = find_named(LIBRARY, DELETE_NAMES)
    deleted = 0
    for name in DELETE_NAMES:
        paths = found_bad[name]
        if not paths:
            print(f"  already gone: {name}")
            continue
        for path in paths:
            path.unlink()
            deleted += 1
            print(f"  deleted: {path}")
    print(f"Deleted {deleted} file(s).")

    rag = get_rag()
    print("\n== Removing capped files from the index")
    for name in CAPPED_NAMES:
        removed = rag.delete_source(name)
        print(f"  {name}: removed {removed:,} chunks")

    print("\n== Re-ingesting capped files with the raised limits")
    found_capped = find_named(LIBRARY, CAPPED_NAMES)
    failed: list[str] = []
    for i, name in enumerate(CAPPED_NAMES, 1):
        paths = found_capped[name]
        prefix = f"[{i:>2}/{len(CAPPED_NAMES)}]"
        if not paths:
            failed.append(f"{name}: file not found in the library")
            print(f"{prefix} MISSING: {name}")
            continue
        path = sorted(paths)[0]
        if len(paths) > 1:
            print(f"{prefix} note: {len(paths)} copies of {name}; ingesting {path}")
        print(f"{prefix} ingesting {name}", flush=True)
        try:
            result = ingest_path(path)
        except Exception as exc:  # noqa: BLE001 — keep going and report at the end
            failed.append(f"{name}: {exc}")
            print(f"{prefix} FAIL: {name} — {exc}")
            continue
        chunks = int(result.get("chunks_indexed", 0))
        print(f"{prefix} {chunks:,} chunks — {result.get('message', '')}")
        for warning in result.get("warnings", []):
            print(f"        warning: {warning}")
            if "capped" in warning or "chunk limit" in warning or "OCR budget" in warning or "truncated" in warning:
                failed.append(f"{name}: {warning}")

    print("\n== What is still not ingested")
    indexed = set(get_rag().list_sources())
    missing: list[str] = []
    seen: set[str] = set()
    for path in discover_documents(LIBRARY):
        if path.name in seen:
            continue
        seen.add(path.name)
        if path.name not in indexed:
            missing.append(str(path.relative_to(LIBRARY)))
    print(f"Supported filenames in the library: {len(seen):,}")
    print(f"Filenames in the index: {len(indexed):,}")
    print(f"Library filenames not in the index: {len(missing):,}")
    for item in missing:
        print(f"  NOT INGESTED: {item}")
    if failed:
        print("\nCapped-file problems:")
        for item in failed:
            print(f"  {item}")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
