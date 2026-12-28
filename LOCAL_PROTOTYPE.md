# Project SPK — Personal Local Prototype (Lenovo laptop)

> See **[DEPLOYMENT_LAPTOP.md](DEPLOYMENT_LAPTOP.md)** for the current
> architecture (two RAG corpora + one open-source model for both regulatory
> answers and coding), the Deployment Laptop code-location convention, and
> model-choice guidance. This doc has the detailed step-by-step mechanics
> (WSL2, desktop icon, model swapping, agent mode, offline behavior) that
> doc builds on.

Purpose: give you a working sandbox to test the self-hosted architecture
(local model instead of the OpenAI API) on your own Lenovo laptop, in the
run-up to buying an RTX 5090 or RTX PRO 6000 Blackwell workstation. This is
**not** a change to production — Project SPK on Railway keeps using the
OpenAI API exactly as it does today. This is a second, independent copy of
the app that only you run, only on your laptop.

This laptop copy is meant to work like a standalone desktop app — closer to
Word than to a hosted web service:

- **Everything runs locally.** No OpenAI API call is ever made — chat,
  embeddings, and vision/OCR all go to a model running on this laptop via
  Ollama. See "Working fully offline" below for exactly what that does and
  doesn't require internet for.
- **The model is swappable.** Change it any time with one command — see
  "Swapping the model" below — without touching any app code.
- **It has a desktop icon** (see the section further down) so it opens like
  a normal app, not a terminal + browser tab.
- **It can run an experimental agent mode** that lets the model search the
  library, read a document, and draft a report on its own — a first
  prototype of the "agents on government terminals" feature planned for the
  hosted app. See "Agent mode" below.

## Why this works with (almost) no code changes

`app/config.py` already exposes `OPENAI_BASE_URL`, and both `app/llm.py`
and `app/embeddings.py` build the OpenAI client from it:

```python
client = OpenAI(api_key=settings.openai_api_key, base_url=settings.openai_base_url or None)
```

Ollama serves an OpenAI-compatible API, so pointing `OPENAI_BASE_URL` at
`http://127.0.0.1:11434/v1` makes the existing chat, embeddings, and vision
OCR code paths talk to a model running on your laptop instead of OpenAI's
servers. No app code changes — just a different `.env`.

## What you get vs. what you're prototyping

| | Laptop, CPU-only | Laptop with a small GPU (e.g. 8GB RTX 5050/4060) | Eventual RTX 5090 / PRO 6000 box |
|---|---|---|---|
| Model size | 3B | 8B, fully in VRAM | 14B–70B+ class |
| Context budget | Kept modest (`MAX_CONTEXT_CHARS=40000`) | Modest, but the model itself answers faster | Expanded (60k–100k+ tokens) as planned |
| Speed | Slow | Meaningfully faster — real CUDA acceleration, same code path as the production box | Fast — that's the whole point of the GPU purchase |
| Purpose | De-risk the software setup | De-risk the setup *and* get a legitimate (if small-scale) preview of GPU-accelerated serving | Production-grade self-hosted serving for the team |

If your laptop has a discrete NVIDIA GPU, this stops being a pure software
rehearsal — Ollama running through CUDA on that GPU is the same mechanism
the 5090/PRO 6000 box will use, just with far less VRAM (8GB vs. 32–96GB).
That means smaller models and a smaller context window, but the *speed
character* (fast decode, prefill still the main wait) will feel closer to
the real thing than CPU-only inference ever would.

## One-time setup

While connected to the internet:

```bash
./scripts/setup_local_prototype.sh
```

This installs Ollama, detects your RAM (and GPU, if any), pulls a
right-sized chat model and the `nomic-embed-text` embedding model, creates
a Python virtualenv, installs dependencies, and writes `.env` from
`.env.local.example`.

Force a specific model instead of auto-detection:

```bash
./scripts/setup_local_prototype.sh --model qwen3:14b
```

### Running Windows instead of Linux? Use WSL2

Do all of this inside **WSL2** (Ubuntu) — Ollama's Linux install works
unmodified there, and if your laptop has a discrete NVIDIA GPU, WSL2 passes
it through so Ollama gets real CUDA acceleration, not just CPU.

**1. Install WSL2 with Ubuntu** (from an elevated PowerShell):

```powershell
wsl --install -d Ubuntu
```

Reboot if prompted, then open the "Ubuntu" app from the Start menu and
finish the first-run username/password setup.

**2. If you have a discrete NVIDIA GPU, verify passthrough works.** You do
**not** install a separate Linux NVIDIA driver inside WSL2 — the Windows
driver handles it. Just confirm it's visible from inside Ubuntu:

```bash
nvidia-smi
```

If that shows your GPU and its VRAM, you're set. If it's not found, update
to the latest NVIDIA driver on the **Windows** side (Game Ready or Studio
driver, whichever you already use) and try again — recent drivers on
Windows 11 support this automatically.

**3. Give WSL2 enough memory.** By default WSL2 caps itself at a fraction
of your system RAM, which can starve a 7B+ model. Create/edit
`C:\Users\<you>\.wslconfig` (in Windows, not inside Ubuntu):

```ini
[wsl2]
memory=24GB
processors=12
```

Then from PowerShell: `wsl --shutdown`, and reopen the Ubuntu app.

**4. Get the code and run setup, inside Ubuntu:**

```bash
git clone https://github.com/prattw/project_SPK.git
cd project_SPK
git checkout cursor/laptop-local-prototype-a548   # this branch, until merged
./scripts/setup_local_prototype.sh
```

The script's GPU-detection will pick an 8B model automatically if it sees
an 8GB-class laptop GPU (e.g. an RTX 5050/4060) — that's the sweet spot: it
fits fully in VRAM with room for a modest context window, rather than
spilling to slow CPU offload the way a 14B model would on 8GB.

**5. Run the app** and open it from your normal Windows browser — WSL2
forwards `localhost` automatically:

```bash
source .venv/bin/activate
./start.sh
```

Then browse to `http://127.0.0.1:8000` from Windows, same as if it were
running natively.

## Running it

```bash
source .venv/bin/activate
./start.sh
# open http://127.0.0.1:8000
```

## Why a short question used to take minutes

Two things in the local model, not in the Python around it:

- **qwen3 "thinks" before it answers.** With thinking left on, a question like "why is the sky blue" spends several minutes on hidden reasoning and the screen just says "Working on your answer." Ordinary chat now sends `reasoning_effort=none` to a local Ollama server, so that pass is skipped. Set `LOCAL_MODEL_THINK=on` in `.env` if you want the reasoning back. Cloud OpenAI is unchanged.
- **The prompt was bigger than the model's window.** Ollama loads qwen3 with a 4096-token context. Asking for a 4096-token answer on top of a long retrieved-document prompt made Ollama keep about half the window and drop the rest — including the instructions that say how to cite a publication. The app now keeps the question and the citation rules, and only sends as much retrieved text as the window can hold. The chat screen also shows a running timer (`12s`, `1m 05s`) while an answer is in progress.

A question that isn't about the library (the sky, for example) still won't cite a USACE publication: the model is told to ignore retrieved pages that aren't relevant rather than attach an unrelated document. Ask about a regulation, a spec, or an uploaded file and the citations come from those pages.

## Swapping the model

The model is intentionally not hardcoded anywhere in the app — `app/llm.py`
and `app/embeddings.py` just read whatever `OPENAI_MODEL` (and
`OPENAI_EMBEDDING_MODEL`, `OPENAI_VISION_MODEL`) says in `.env`. To try a
different chat model:

```bash
./scripts/switch_local_model.sh qwen3:14b
```

This pulls the model with Ollama if it isn't local yet, and updates
`OPENAI_MODEL` in `.env` for you. Restart the app (`./start.sh`) afterward.
Pick a size that fits your laptop's RAM/VRAM — see the sizing table above.

`OPENAI_VISION_MODEL` (used for scanned-PDF OCR and image uploads) is
separate on purpose — most chat models have no image understanding at all,
so this needs its own, vision-capable model regardless of which chat model
you're using:

```bash
./scripts/switch_local_model.sh --vision qwen2.5vl:7b
```

See "Fixing OCR on scanned PDFs" under bulk-loading below if OCR isn't
producing any text.

A couple of things to know when swapping:

- **Embedding model swaps are riskier.** Changing `OPENAI_EMBEDDING_MODEL`
  after documents are already indexed makes the existing vectors in
  `chroma_db_local/` incompatible with new queries (different model, different
  vector space). If you change the embedding model, delete `chroma_db_local/`
  and re-ingest.
- **Agent mode needs a tool-calling model.** If you turn on Agent mode (next
  section), the model must support OpenAI-style tool/function calling.
  Qwen3, Llama 3.1+, and Mistral-Nemo all do; check
  [ollama.com/search?c=tools](https://ollama.com/search?c=tools) for the
  current list before switching — this is also the fastest way to tell
  whether a newer model family than whatever's named here has shown up.

## Agent mode (experimental, tool-calling)

`.env.local.example` sets `ENABLE_AGENT_MODE=true` on this laptop prototype
only — production on Railway has this off (`ENABLE_AGENT_MODE` defaults to
`false`) and doesn't show any of this. It's a first, deliberately small
prototype of the "agents on government terminals" idea for the hosted app:
instead of one retrieval pass + one answer, the model can take a few steps
on its own before responding.

When it's on, an **"Agent mode"** checkbox appears above the chat box. With
it checked, the model can call these tools, entirely against your local
index — no network calls, no code execution, no arbitrary file access:

| Tool | What it does |
|---|---|
| `search_documents` | Semantic search over the local library (same retrieval the normal chat uses) |
| `list_documents` | Lists every indexed document's filename, doc number, title, category |
| `read_document` | Reads one specific document's indexed text in page order (for "summarize this file") |
| `draft_docx_report` | Writes a Word document to `data_local/_agent_output/` on this laptop |

The chat reply shows a collapsible **"Agent steps"** trace above the answer
so you can see exactly which tools it called and in what order — useful
both for trust (did it actually check the documents?) and for debugging a
model that isn't calling tools the way you'd expect.

Known limitations of this first pass:

- **Smaller/CPU-tier models are unreliable at tool calling.** A 3B model
  will often ignore the tools entirely or produce malformed calls. This
  works best on the 7B+ tier models the setup script picks for 16GB+ RAM or
  an 8GB+ GPU.
- **It's capped at a few steps per turn** (`AGENT_MAX_STEPS=6` in `.env`) so
  a confused model can't loop forever — if it runs out of steps, it's asked
  once more, without tools, to just answer with whatever it's found so far.
- **This is a prototype, not the government-terminal agent feature itself.**
  It has no access to anything outside this app's own document index and
  output folder — no shell, no arbitrary filesystem, no other applications.
  Treat it as a testbed for what a tool-using model on local hardware can
  and can't do reliably, ahead of designing the real feature.

## Desktop icon / app-like window (Windows)

Once you've confirmed the app runs via `./start.sh` at least once (above),
you can set up a normal-looking desktop icon so you don't have to open a
terminal every time. This is entirely on the Windows side — it starts the
WSL2 backend for you in the background and opens the app in a chromeless
browser window (no address bar or tabs), so it looks and feels like a
standalone app rather than a browser tab.

This laptop instance is branded **"Moli Beans"** — a rename local to this
desktop shortcut and browser tab only. It's set via `APP_DISPLAY_NAME` and
`APP_ICON_PATH` in `.env` (see `.env.local.example`); production on Railway
doesn't set either, so it keeps showing "Project SPK" as before.

Clicking the shortcut shows a small white window with a candy-cane status
bar, and the app is meant to be open within one minute. The shortcut runs a
copy of the launcher under `%LOCALAPPDATA%\MoliBeans`, so after a `git pull`
that changes `Start-MoliBeans.ps1`, run `Install-MoliBeansShortcut.ps1`
again or the icon keeps using the old copy. A second click while it is
still opening waits for the same launch instead of starting a second server.

Files live in `scripts/windows/` in this repo:

| File | Purpose |
|---|---|
| `app-icon.ico` | The icon used for the shortcut (Moli, the actual cat) |
| `Start-MoliBeans.ps1` | Starts the backend in WSL2 if needed, opens the app window |
| `Stop-MoliBeans.ps1` | Stops the backend inside WSL2 |
| `Install-MoliBeansShortcut.ps1` | One-time installer — creates the Desktop/Start Menu icon |
| `Remove-ShortcutArrow.ps1` | Optional: removes the little shortcut-arrow badge from all desktop icons |
| `Restore-ShortcutArrow.ps1` | Undoes `Remove-ShortcutArrow.ps1` |

**Install (run once):** open the repo folder in File Explorer — from the
address bar, go to `\\wsl.localhost\Ubuntu\home\<you>\Deployment-Laptop\scripts\windows`
(swap `<you>` for your WSL username, and the folder name for wherever you
actually cloned it) — then open a PowerShell window there
(Shift+Right-click the folder background → "Open PowerShell window here")
and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-MoliBeansShortcut.ps1
```

This copies the launcher and icon to `%LOCALAPPDATA%\MoliBeans` (so the
shortcut doesn't depend on the WSL2 network path staying mounted) and
creates a **"Moli Beans"** icon on your Desktop and in the Start Menu.
Windows always opens `.ps1` files in Notepad by default when
double-clicked — that's expected; running it via the command above is the
one-time exception, and it only affects this script's process, not your
system's execution policy.

**Use it:** double-click the "Moli Beans" icon. First launch takes a few
seconds while the backend starts inside WSL2 (subsequent launches are
faster if it's already running). To pin it to the taskbar, right-click the
Desktop icon and choose **Pin to taskbar**.

**Stop it:** run `Stop-MoliBeans.ps1` from `%LOCALAPPDATA%\MoliBeans`, or
just `wsl --shutdown` from PowerShell to stop everything running in WSL2.

**One thing to double-check:** `Start-MoliBeans.ps1` (and `Stop-MoliBeans.ps1`)
have `$ProjectDir`/`$WslUser` set to `~/Deployment-Laptop`/`cyrus`. If you
cloned the repo somewhere else, or your WSL2 Linux username is different
(check with `whoami` in the Ubuntu terminal), open those files and update
those lines before installing the shortcut — otherwise the launcher won't
find the app to start, or will start it under the wrong user's home
directory (which looks like a missing `.venv` even though it isn't).

**If double-clicking the icon seems to do nothing:** the shortcut runs the
launcher with its window hidden, so on success you'd only ever see the app
window appear — no console, nothing else. If it *fails* instead, there's
nothing to see either by design, so check
`%LOCALAPPDATA%\MoliBeans\moli-beans-launcher.log` (a plain text file,
timestamped) for what happened, or a message box should have popped up
explaining it. For live output instead of the log, run
`%LOCALAPPDATA%\MoliBeans\Start-MoliBeans.ps1` directly from a normal
PowerShell window.

This is purely a Windows-side convenience layer — it doesn't change
anything about the app itself, and macOS/Linux versions of "double-click
to launch" would use the equivalent native mechanism (an `.app` bundle or
a `.desktop` file) if you ever need one.

**Removing the little shortcut-arrow badge (optional, cosmetic):** that
arrow is a built-in Windows overlay drawn on *every* `.lnk` shortcut on
the system — it's not a property of any single icon, so there's no way to
remove it from just the Moli Beans icon while keeping it elsewhere. If you
want it gone everywhere, run (from an elevated/Administrator PowerShell
window):

```powershell
powershell -ExecutionPolicy Bypass -File .\Remove-ShortcutArrow.ps1
```

This swaps Explorer's shortcut-arrow overlay for a transparent icon; it
doesn't change how shortcuts behave, only how they look. It's fully
reversible with `Restore-ShortcutArrow.ps1` (same folder, also needs
Administrator).

## Important: separate data, separate index

`.env.local.example` points `CHROMA_PERSIST_DIR` at `chroma_db_local/` and
`DATA_DIR` at `data_local/` — deliberately different from the folders your
regular local dev checkout might use. This avoids two problems:

1. **Embedding incompatibility.** Ollama's `nomic-embed-text` produces
   different vectors (different dimensions, different space) than OpenAI's
   `text-embedding-3-small`. A Chroma index built with one is meaningless
   to the other. Never point this prototype at a `chroma_db/` that was
   built against OpenAI embeddings.
2. **No accidental production data.** This is a personal sandbox — upload
   test documents you don't mind experimenting with, not the live
   production document library.

To try it out, upload a PDF or two through the UI and ask questions, same
as the production app. Expect noticeably slower answers and a less capable
model than the Railway/OpenAI version — that's the hardware, not a bug.

## Bulk-loading a document library (e.g. a "Master Library" folder)

If you already have a folder of documents on the laptop you want indexed —
rather than uploading files one at a time through the UI — use
`scripts/bulk_ingest.py`. It walks a folder recursively, indexes every
supported file, and is safe to interrupt and re-run (it skips filenames
already in the index).

**1. Stop the app first.** ChromaDB doesn't support two processes writing
to the same index at once, and `./start.sh` holds it open:

```bash
# In the terminal running ./start.sh, press Ctrl+C.
# Or, from another terminal:
pkill -f uvicorn
```

**2. Find the folder from inside WSL2.** Windows drives are mounted under
`/mnt/<drive letter>/`, so a folder that's `C:\Users\CYRUS\Documents\Master
Library` in Windows Explorer is this path inside Ubuntu:

```bash
/mnt/c/Users/CYRUS/Documents/Master Library
```

(Swap `CYRUS` and the folder name for whatever's actually in your path —
this works the same way for any folder under any Windows drive letter.)

**3. Run the bulk ingest**, quoting the path because it has a space in it:

```bash
source .venv/bin/activate
python scripts/bulk_ingest.py "/mnt/c/Users/CYRUS/Documents/Master Library"
```

It prints one line per file (`OK`, `SKIP`, or `FAIL`) plus a running count,
so you can watch progress or leave it running in the background for a large
library. Supported file types: `.pdf .docx .xlsx .csv .pptx .txt .md .xml
.xer .ifc`, plus common image/CAD formats stored for reference. Unsupported
files are skipped, not treated as errors.

Add `--corpus gov` (or `--corpus textbook` for a second reference-material
folder) to tag every chunk from that run so the two source collections stay
distinguishable later — see
[DEPLOYMENT_LAPTOP.md](DEPLOYMENT_LAPTOP.md#setting-up-the-two-rag-corpora)
for why. It's a label only; both corpora are still searched together.

**4. Restart the app** once it finishes:

```bash
./start.sh
```

Your uploaded/ingested documents now live in `chroma_db_local/` and
`data_local/` on this laptop only — see the embedding-incompatibility note
above for why this can never be merged with production's index.

### Fixing OCR on scanned PDFs (every page comes back `EMPTY`)

If `bulk_ingest.py`'s output looks like this for every file — `0 chunks`,
taking anywhere from tens of seconds to several minutes each, never any
`OK` lines — the configured chat model has no image understanding at all:

```
[    1/4429] EMPTY: Accounting_pt1.Scan2026-10-22_153923.pdf — 0 chunks in 263.1s
[    2/4429] EMPTY: Advances in Financial ML Scan2026-09-18_150300.pdf — 0 chunks in 101.6s
```

Scanned pages (no embedded text layer) are only indexed via a vision-OCR
fallback — see `OPENAI_VISION_MODEL` in `.env.local.example`. Most Ollama
chat models (qwen2.5, qwen3, llama3.1+) are text-only: pointing one at a
page image doesn't raise an error, it just silently transcribes nothing, so
every scanned document "finishes" with zero searchable content and no
warning anywhere in the output. (The slow per-file time above isn't the
clue by itself — a local vision model doing real OCR is also slow — the
real tell is that **every single file** comes back `EMPTY`, never `OK`.)

Fix it by pointing `OPENAI_VISION_MODEL` at an actual vision-capable model:

```bash
./scripts/switch_local_model.sh --vision qwen2.5vl:7b
# or: ./scripts/switch_local_model.sh --vision llava:7b
```

This pulls the model and updates `.env`. Restart the app (`./start.sh`), then
re-run the exact same `bulk_ingest.py` command from step 3 above — it's safe
to re-run: files that finished with 0 chunks were never actually recorded in
the index (nothing to show for them in Chroma), so they'll be retried
automatically, while anything that already indexed real content is skipped.

A couple of things worth knowing before re-running against a large library:

- **This is genuinely slow on CPU-only or low-VRAM hardware.** Each scanned
  page is a separate vision-model call; a library with thousands of scanned
  pages at even 10-30s/page can take a long time. Check whether Ollama is
  actually using your GPU (`nvidia-smi` while a page is OCR'ing should show
  load) — CPU-only vision inference is dramatically slower.
- **If that's too slow to be practical**, route just the vision/OCR calls to
  real OpenAI while keeping everyday chat on your local Ollama model —
  `OPENAI_VISION_API_KEY` (+ optional `OPENAI_VISION_BASE_URL`) overrides
  `OPENAI_API_KEY`/`OPENAI_BASE_URL` for vision calls only:

  ```bash
  # .env
  OPENAI_VISION_API_KEY=sk-your-real-openai-key-here
  OPENAI_VISION_MODEL=gpt-4o-mini
  # OPENAI_VISION_BASE_URL left unset — defaults to real api.openai.com,
  # not whatever OPENAI_BASE_URL points at.
  ```

  Restart the app afterward. This typically turns "tens of minutes per page
  on a laptop GPU" into a couple of seconds per page — but the pages
  themselves get sent to OpenAI's servers for that call (chat and embeddings
  stay exactly where they were). Worth it if your documents aren't sensitive
  enough to require staying fully local; not worth it if they are.

- **If a long document's OCR output looks incomplete**, check the ingest
  output for a line like `reached the 60-page OCR budget at page 61 of 340;
  further scanned/image pages were not transcribed`. `MAX_OCR_PAGES` (default
  60) bounds how many pages of a single document get OCR'd at all, as a
  time/cost guard — raise it in `.env` (e.g. `MAX_OCR_PAGES=300`) if you want
  full coverage of long scanned documents. This is independent of local vs.
  cloud OCR; it just matters more once OCR is fast enough that running it
  wasn't the bottleneck in the first place.

  Truncated files are already recorded in the index with their partial
  chunks, so a plain re-run of `bulk_ingest.py` will **not** retry them — it
  only retries files with zero recorded chunks. Delete the old partial
  chunks first with `scripts/delete_sources.py`, then re-run the ingest:

  ```bash
  # Preview what would be removed (no changes made):
  python scripts/delete_sources.py --contains "Corporate_Finance" --dry-run

  # Actually remove the truncated chunks, then re-run bulk_ingest.py:
  python scripts/delete_sources.py --contains "Corporate_Finance"
  python -u scripts/bulk_ingest.py "/path/to/Master Library" | tee ~/bulk_ingest.log
  ```

  `--contains` matches by substring against every indexed filename
  (case-insensitive), which is handy since scanned files often have a
  timestamp suffix appended by the scanner. Use exact filenames instead
  (positional args or `--from-file`) if you need to target specific files
  precisely.

## Working fully offline

Once setup is done, day-to-day use needs **no internet at all** — chat,
uploads/ingest, the document library, and Agent mode all run against
services on `127.0.0.1` (the app, Ollama, and the local Chroma index).
Nothing about answering a question or drafting a report calls out anywhere.

What still needs internet, and only ever once:

- **Initial setup** (`./scripts/setup_local_prototype.sh`) — installing
  WSL2/Ubuntu, installing Ollama, and `ollama pull`-ing the models. After
  that, the models live on disk under Ollama's local model store.
- **Switching to a new model** (`./scripts/switch_local_model.sh`) — same
  reason, it's a one-time download of that model.
- **Installing the desktop shortcut** the first time — copying files
  locally, no network involved, but if you haven't cloned the repo yet
  that step obviously needs it.

A couple of optional features in the UI *do* reach out to the internet if
you use them, and will just fail harmlessly (an error message, nothing
crashes) if you click them with no connection:

- The **"Sync Publications"** button checks USACE/federal publication
  websites for newly listed documents — not needed for chat or search to
  work, only for that specific update-check feature.
- Links in the **Document Library** tab that point to
  `publications.usace.army.mil` or `usace.army.mil` open the public USACE
  site in a browser tab — informational only, not something the app itself
  depends on.

Everything else — including the desktop icon launch, WSL2 backend startup,
and the chromeless app window — works completely offline, the same way a
locally installed desktop application does. This is the same self-hosted
pattern a separate effort (the `austere-offline` branch) built for a
different laptop aimed at field/no-internet deployment; that branch is
about packaging a *standalone kit* for someone else to carry, while this
one is about your own development/testing laptop, but the underlying
"local Ollama model instead of OpenAI" mechanism is identical.

## What this does *not* cover

- **Vision OCR for scanned pages.** Routes through its own `OPENAI_VISION_MODEL`
  (see "Fixing OCR on scanned PDFs" below) — a small local vision model doing
  OCR on a laptop CPU will be slower and lower quality than GPT-4o-mini. Fine
  for testing that the code path works; don't judge OCR quality by it.
- **Production changes of any kind.** Nothing here touches `railway.toml`,
  `railway.json`, the `Dockerfile`, or any Railway environment variable.

## When the RTX 5090 / PRO 6000 box arrives

The setup pattern carries over directly: same `OPENAI_BASE_URL` trick,
same Ollama (or vLLM, for more throughput) backend, just bigger models and
a larger `MAX_CONTEXT_CHARS`. Anything you learn tuning retrieval settings
or prompts on this laptop prototype should transfer to that box with
little more than an `.env` change.
