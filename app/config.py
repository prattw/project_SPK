from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8")

    # OpenAI — chat (GPT) and embeddings with one API key
    openai_api_key: str = ""
    # Override the API root for Azure OpenAI, a proxy, or a local gateway.
    # Leave blank to use the OpenAI SDK default (https://api.openai.com/v1).
    openai_base_url: str = ""
    openai_model: str = "gpt-4o-mini"
    openai_max_tokens: int = 4096
    # Local Ollama only (see app/llm.py). Ollama's default context window is
    # 4096 tokens. 0 means "assume that default" — set OPENAI_NUM_CTX only if
    # this machine's model was actually loaded with a larger window, so the
    # prompt budget and the server agree. Sending a larger window than the
    # GPU can hold just pushes the model off the GPU.
    openai_num_ctx: int = 0
    # auto: on a local Ollama server, turn off hidden "thinking" (qwen3 will
    # otherwise spend minutes writing reasoning the user never sees, and can
    # use up the whole answer budget before producing any text). "on" leaves
    # thinking enabled. "off" is the same as auto for local servers; cloud
    # OpenAI never receives this switch.
    local_model_think: str = "auto"
    # Model used for vision calls (image description, scanned-PDF OCR). Empty
    # = reuse OPENAI_MODEL. gpt-4o-mini (the default OPENAI_MODEL) supports
    # vision, so production needs no override. Local/Ollama setups often pick
    # a text-only chat model (e.g. qwen2.5:7b-instruct, qwen3:8b) that has no
    # image understanding at all — pointing OPENAI_MODEL's non-vision model at
    # an image doesn't error, it just silently produces no transcription, so
    # every scanned page/document ends up indexed with zero chunks and no
    # warning. Set this to a vision-capable model (e.g. qwen2.5vl:7b via
    # Ollama; see ollama.com/search?c=vision) to fix OCR without changing
    # which model handles everyday chat.
    openai_vision_model: str = ""
    # Separate credentials/endpoint for vision calls only (scanned-PDF OCR,
    # image uploads). Lets a local/Ollama setup send everyday chat to a local
    # model while routing just the (often much slower, locally) vision calls
    # to real OpenAI — e.g. a laptop GPU doing real OCR on a scanned document
    # can take tens of minutes per file; gpt-4o-mini typically does the same
    # page in a couple of seconds. Leave both blank to reuse OPENAI_API_KEY /
    # OPENAI_BASE_URL for vision too (current default, unaffected). If set,
    # OPENAI_VISION_API_KEY alone is enough — OPENAI_VISION_BASE_URL defaults
    # to blank (real api.openai.com) rather than inheriting a local
    # OPENAI_BASE_URL override, since the two are typically pointed at
    # different places on purpose. Remember to also set OPENAI_VISION_MODEL
    # to a real OpenAI vision model (e.g. gpt-4o-mini) when enabling this —
    # a local Ollama model tag isn't valid against the real OpenAI API.
    openai_vision_api_key: str = ""
    openai_vision_base_url: str = ""
    openai_embedding_model: str = "text-embedding-3-small"
    embedding_provider: str = "openai"
    embedding_batch_size: int = 128

    # Optional: Voyage embeddings only (if you switch EMBEDDING_PROVIDER=voyage)
    voyage_api_key: str = ""
    voyage_embedding_model: str = "voyage-3"

    # Display name/icon shown in the UI (browser tab, header, About panel).
    # Defaults preserve production branding; the local prototype's .env
    # overrides these to rebrand just that instance — see LOCAL_PROTOTYPE.md.
    app_display_name: str = "Project SPK"
    app_icon_path: str = ""  # e.g. /static/img/moli-beans-icon.png; empty = no favicon, USACE logo on welcome screen
    app_welcome_title: str = "USACE Policies and Publications AI Agent"

    host: str = "0.0.0.0"
    port: int = 8000
    app_api_key: str = ""
    max_upload_mb: int = 300

    # Access roster — only these emails can sign in. Comma-separated; override
    # with the ACCESS_ROSTER env var. Empty string disables the roster gate.
    access_roster: str = (
        "william.a.pratt@usace.army.mil,"
        "daniel.t.osborne@usace.army.mil,"
        "cameron.l.sessions@usace.army.mil,"
        "ike.m.ukachi@usace.army.mil,"
        "nicholas.j.ivy@usace.army.mil,"
        "jesse.j.schlunegger@usace.army.mil,"
        "matthew.parks@usace.army.mil,"
        "hans.w.fotta@usace.army.mil,"
        "nicole.a.castle@usace.army.mil,"
        "angela.c.delwiche@usace.army.mil,"
        "suzanne.monk@usace.army.mil,"
        "shakib.a.waheedi@usace.army.mil,"
        "anita.y.sie@usace.army.mil,"
        "robert.m.mctighe@usace.army.mil,"
        "chi.m.bui@usace.army.mil,"
        "richard.l.wells@usace.army.mil"
    )
    # Secret for signing login tokens. Set AUTH_SECRET in production so sessions
    # survive restarts; falls back to APP_API_KEY, then an ephemeral boot secret.
    auth_secret: str = ""
    auth_token_hours: int = 24  # users must sign in again after this long

    # Empty / default → {DATA_DIR}/usage.db so metrics stay on the Railway volume.
    # Override only if you intentionally use a different persistent path.
    usage_db_path: str = ""
    usage_admin_emails: str = "william.a.pratt@usace.army.mil"

    chroma_persist_dir: str = "./chroma_db"
    data_dir: str = "./data"

    collection_name: str = "documents"
    chunk_size: int = 1000
    chunk_overlap: int = 150

    retrieval_top_k: int = 8
    max_retrieval_candidates: int = 40
    max_retrieval_candidates_with_library: int = 80
    max_context_chars: int = 120_000
    max_chunks_per_source: int = 8
    max_focus_chunks_per_source: int = 4

    max_extract_chars_per_file: int = 12_000_000
    max_chunks_per_file: int = 6_000
    max_pdf_pages: int = 2_500
    pdf_background_page_threshold: int = 75
    pdf_progress_every_pages: int = 25
    pdf_embed_flush_chunks: int = 250
    # Pages whose embedded text is shorter than this are treated as scanned/image
    # pages and sent through vision OCR (so scanned PDFs become searchable).
    pdf_ocr_min_chars: int = 24
    max_ocr_pages: int = 60  # cap OCR calls per document to bound time/cost
    allow_index_reset: bool = False  # set true only for local admin; never in production UI
    warm_index_on_startup: bool = True  # background-load the vector index at boot so the first request isn't slow

    # Retrieval tuning for spec/submittal comparison sessions
    library_retrieval_slots: int = 24
    section_search_limit: int = 40
    min_library_chunks_in_context: int = 12
    library_subquery_slots: int = 8

    # Agent mode (tool-calling) — off by default everywhere, including
    # production. Enabled explicitly on the local prototype's .env to
    # experiment with a local model that can search the index, read a
    # document, and draft a docx report, ahead of a future "agents on
    # government terminals" feature for the hosted app. Requires a chat
    # model that supports OpenAI-style tool calling (most modern Ollama
    # models do; see LOCAL_PROTOTYPE.md).
    enable_agent_mode: bool = False
    agent_max_steps: int = 6
    # Field copies set this so the app stays on this computer: local model
    # only, no cloud key, and no publication-site checks.
    offline_only: bool = False

    @property
    def roster_emails(self) -> frozenset[str]:
        return frozenset(
            email.strip().lower()
            for email in self.access_roster.split(",")
            if email.strip()
        )

    @property
    def usage_admin_emails_set(self) -> frozenset[str]:
        return frozenset(
            email.strip().lower()
            for email in self.usage_admin_emails.split(",")
            if email.strip()
        )

    @property
    def chroma_path(self) -> Path:
        return Path(self.chroma_persist_dir)

    @property
    def data_path(self) -> Path:
        return Path(self.data_dir)

    @property
    def max_upload_bytes(self) -> int:
        return self.max_upload_mb * 1024 * 1024


settings = Settings()


def enforce_offline_settings() -> None:
    """Refuse a field copy that would call a cloud service."""
    if not settings.offline_only:
        return
    import os

    os.environ["ANONYMIZED_TELEMETRY"] = "FALSE"
    os.environ["HF_HUB_OFFLINE"] = "1"
    base = (settings.openai_base_url or "").lower()
    if not any(marker in base for marker in ("127.0.0.1", "localhost", "[::1]")):
        raise RuntimeError(
            "OFFLINE_ONLY requires the model server on this computer "
            "(OPENAI_BASE_URL=http://127.0.0.1:11434/v1)."
        )
    if settings.openai_vision_api_key.strip():
        raise RuntimeError("OFFLINE_ONLY does not use a cloud vision API key.")
    if settings.embedding_provider.lower() != "openai":
        raise RuntimeError("OFFLINE_ONLY uses the local embedding model.")


enforce_offline_settings()
