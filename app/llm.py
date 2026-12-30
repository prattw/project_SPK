from __future__ import annotations

import base64
import mimetypes
import re
from pathlib import Path
from typing import Any

from openai import BadRequestError, OpenAI

from app.config import settings
from app.token_usage import record_chat_usage

# Sentinel distinguishing "no api_key/base_url override given" (use the
# OPENAI_API_KEY/OPENAI_BASE_URL settings) from "explicitly overridden to a
# blank string" (e.g. force the real api.openai.com default rather than
# inheriting a local OPENAI_BASE_URL) — `None` can't do this since `None` and
# `""` both need to mean something different from "not provided at all."
_UNSET = object()

# Ollama loads qwen3 with a 4096-token window unless a Modelfile says otherwise.
_DEFAULT_LOCAL_NUM_CTX = 4096
# This model's tokenizer measured ~3 characters per token on document prose
# (the usual 4-per-token estimate overflowed the window).
_LOCAL_CHARS_PER_TOKEN = 3
# Room reserved for the system prompt, the citation list, and the question
# when deciding how much retrieved text to pack. _fit_prompt is the backstop.
_LOCAL_PROMPT_OVERHEAD_CHARS = 4500


def _is_local_endpoint(base_url: str | None) -> bool:
    """True for Ollama and anything else bound to this machine.

    Cloud OpenAI (blank base URL) and Azure-style hosts are left alone.
    Port 11434 is Ollama's even when it isn't on localhost (docker).
    """
    if not base_url:
        return False
    host = base_url.lower()
    if any(marker in host for marker in ("127.0.0.1", "localhost", "0.0.0.0", "[::1]")):
        return True
    return ":11434" in host


def _thinking_disabled() -> bool:
    mode = (settings.local_model_think or "auto").strip().lower()
    return mode not in {"1", "true", "yes", "on"}


def local_context_limits(base_url: str | None) -> tuple[int, int] | None:
    """(prompt_char_budget, completion_tokens) for a local model, else None.

    The app's default max_completion_tokens (4096) asks a 4096-token local
    model for an answer as long as its entire window. Any real prompt then
    overflows, and Ollama keeps roughly half the window — which drops the
    citation instructions and the retrieved pages, so the model answers the
    question with nothing to cite. Stay inside the window instead.
    """
    if not _is_local_endpoint(base_url):
        return None
    num_ctx = settings.openai_num_ctx or _DEFAULT_LOCAL_NUM_CTX
    completion = max(256, min(settings.openai_max_tokens, max(256, num_ctx // 4)))
    prompt_tokens = max(256, num_ctx - completion - 128)
    return prompt_tokens * _LOCAL_CHARS_PER_TOKEN, completion


def local_context_char_budget() -> int | None:
    """How much retrieved document text to pack for the chat model, or None on cloud."""
    limits = local_context_limits(settings.openai_base_url or None)
    if limits is None:
        return None
    return max(1200, limits[0] - _LOCAL_PROMPT_OVERHEAD_CHARS)


def _fit_prompt(messages: list[dict[str, Any]], base_url: str | None) -> list[dict[str, Any]]:
    """Shrink a local prompt so the question and citation rules survive.

    Retrieved passages are trimmed first (they sit above the Question marker).
    Anything still over the budget is cut from the middle of the longest
    message, leaving its head and tail in place.
    """
    limits = local_context_limits(base_url)
    if limits is None:
        return messages
    budget = limits[0]
    fitted = [dict(message) for message in messages]

    def total() -> int:
        return sum(len(m["content"]) for m in fitted if isinstance(m.get("content"), str))

    if total() <= budget:
        return fitted

    marker = "\n\n---\n\nQuestion:"
    for message in fitted:
        content = message.get("content")
        if not isinstance(content, str) or marker not in content:
            continue
        over = total() - budget
        if over <= 0:
            break
        head, _, tail = content.rpartition(marker)
        note = "\n\n[… retrieved passages omitted to fit the local model's context window …]"
        keep = max(0, len(head) - over - len(note))
        message["content"] = head[:keep].rstrip() + note + marker + tail

    while total() > budget:
        idx = max(
            range(len(fitted)),
            key=lambda i: len(fitted[i]["content"]) if isinstance(fitted[i].get("content"), str) else 0,
        )
        content = fitted[idx].get("content")
        if not isinstance(content, str) or len(content) < 240:
            break
        over = total() - budget + 40
        cut = min(len(content) - 160, over)
        if cut <= 0:
            break
        mid = len(content) // 2
        half = cut // 2
        fitted[idx]["content"] = content[: mid - half] + "\n…\n" + content[mid + half :]
    return fitted


COMPLIANCE_FORMAT = """Format this answer like a USACE technical compliance review:

- Organize with clear markdown headings and numbered items (e.g., "COMPLIANT ITEMS:", "NON-COMPLIANT OR MISSING ITEMS:", "Recommended Approach:").
- Label each item in bold with a status: **COMPLIANT**, **NON-COMPLIANT**, **PARTIALLY COMPLIANT**, or **NOT VERIFIED**, followed by the evidence.
- Quote the source documents directly when the wording matters, and cite each fact inline using markdown links:
  `[Document Number, Page N](url)` — use the exact URL from the Available citations list when present.
- When a citation includes a local document URL, use that URL. Do not invent a public website link.
- End with a "SUMMARY:" or "Recommended Approach:" section when the answer supports a decision.
- Then add a "Confidence Assessment:" — a level (High/Medium/Low) with a percentage and 1-3 sentences explaining what would raise or lower it.
- Close with this disclaimer:
  "AI Disclaimer: This analysis is an informational aid only and does not replace the judgment, review, or responsibility of qualified USACE personnel. Verify all findings against current regulations and contract requirements."
"""

CONVERSATIONAL_FORMAT = """Answer naturally and directly, like a knowledgeable USACE colleague using ChatGPT.

- Match the user's intent: Q&A, brainstorming, drafting, editing, policy analysis, or practical recommendations.
- Use markdown when it helps (headings, lists, paragraphs) but do NOT force compliance-review templates or status labels unless the user explicitly asked for a compliance audit.
- When you use facts from the provided context, cite inline: `[Document, Page N](url)` when URLs are available.
- When a citation includes a local document URL, use that URL. Do not invent a public website link.
- For drafting, rewriting, or "improve this" requests, give concrete revised prose or bullet suggestions — grammar, clarity, missing maps/tables, structure, etc.
- If context is insufficient, say briefly what is missing instead of repeating "NOT VERIFIED" for every point.
- The retrieved document context may be unrelated to the question (e.g. leftover files from earlier in the session). If it is not relevant, ignore it entirely — answer directly and cite nothing rather than forcing unrelated citations.
- Keep a practical, conversational tone. A short disclaimer is fine at the end when giving substantive technical guidance; skip rigid "Confidence Assessment" blocks unless uncertainty is high.
"""

_DRAFTING_HINT = """
The user wants help drafting or revising text. Lead with the improved wording or outline they can use directly.
"""

_UPLOAD_REVIEW_HINT = """
The context includes uploaded project file(s) (labeled with .pdf/.docx filenames) AND Engineer Regulations from the Document Library.
Treat the uploaded file(s) as the document under review. Treat ER/EM/UFC excerpts as the standards to compare against.
Do NOT treat an ER itself as the user's submittal unless the question explicitly asks about that ER's internal consistency.
"""

_COMPLIANCE_RE = re.compile(
    r"\b("
    r"conform(?:ance|s|ing)?|compli(?:ance|ant)|non-?compliant|"
    r"submittal review|verify against|audit|deficien(?:cy|cies)|"
    r"compare .{0,80}\b(?:to|with|against)\b|"
    r"does (?:this|the) (?:document|chapter|manual)\b.{0,40}\bmeet\b"
    r")\b",
    re.IGNORECASE,
)

_DRAFTING_RE = re.compile(
    r"\b("
    r"draft|write|compose|prepare|rewrite|revise|proofread|edit|"
    r"create a chapter|areas for improvement|areas of improvement|improve(?:ment|ments)?|"
    r"suggest(?:ion|ions)?|better way|make this clearer"
    r")\b",
    re.IGNORECASE,
)

_USACE_DOCS = """The document library follows USACE and federal acquisition conventions:
- ER (Engineer Regulations), EM (Engineer Manuals), EP (Engineer Pamphlets), EC (Engineer Circulars), ECB (Engineering & Construction Bulletins)
- ETL (Engineer Technical Letters), UFC (Unified Facilities Criteria), UFGS (Unified Facilities Guide Specifications)
- CECW/CECI/CEMP memos (HQ policy), FAR, DFARS, AFARS, PGI (acquisition regulations)
- UAI/UDG (USACE Acquisition Instruction and Desk Guide), including IDaC (Integrated Design and Construction)
- AR (Army Regulations) and DA PAM (Army Pamphlets)

When citing, include the document number when shown in the context label (e.g., "ER 1110-345-721").
Authoritative public sources: USACE Publications (publications.usace.army.mil), the USACE Library Program, ERDC Library, and USACE Geospatial Open Data."""


def question_wants_compliance_review(question: str) -> bool:
    """True when the user is asking for a formal compliance/conformance audit."""
    if _COMPLIANCE_RE.search(question):
        return True
    if _DRAFTING_RE.search(question):
        return False
    return False


def question_wants_drafting_help(question: str) -> bool:
    return bool(_DRAFTING_RE.search(question))


def _build_system_prompt(*, grounded: bool, compliance_mode: bool, drafting_mode: bool) -> str:
    fmt = COMPLIANCE_FORMAT if compliance_mode else CONVERSATIONAL_FORMAT
    drafting = _DRAFTING_HINT if drafting_mode and not compliance_mode else ""
    if grounded:
        return f"""You are a construction and federal acquisition assistant for USACE (U.S. Army Corps of Engineers) projects.
Answer using the provided document context (session uploads and/or the Document Library).

{_USACE_DOCS}

When comparing documents, call out differences and alignments explicitly.
If context is insufficient, say what is missing. Be precise and practical.
{drafting}
{fmt}"""
    # Nothing was retrieved. The citation rules in the grounded prompt make a
    # small local model invent a publication number (and a link) for questions
    # that have nothing to do with the library. Don't ask for one.
    return f"""You are a construction and federal acquisition assistant for USACE (U.S. Army Corps of Engineers) projects.
No project documents were retrieved for this question. Answer from general knowledge, in plain language.
Do not cite documents, document numbers, page numbers, or links. Only name a publication when the user actually asked about that publication.
If you are not certain, say so.
{drafting}"""


def _create_completion(
    messages: list[dict[str, Any]],
    *,
    temperature: float,
    tools: list[dict[str, Any]] | None = None,
    model: str | None = None,
    api_key: str | None = _UNSET,
    base_url: str | None = _UNSET,
):
    """Shared low-level chat-completion call with cross-model parameter fallback.

    Newer OpenAI models (gpt-5 family, o-series) require max_completion_tokens
    and reject custom temperature; older ones (gpt-4o family) accept max_tokens.
    `model`/`api_key`/`base_url` override the OPENAI_MODEL/OPENAI_API_KEY/
    OPENAI_BASE_URL settings for this call only (used for vision calls, which
    may need a different model and even a different account/endpoint than
    everyday chat — see OPENAI_VISION_MODEL / OPENAI_VISION_API_KEY). Pass an
    explicit "" for base_url to force the real OpenAI default rather than
    inheriting OPENAI_BASE_URL — omitting the argument entirely inherits it.
    Returns the raw SDK message object (content and, if requested, tool_calls).
    """
    resolved_key = settings.openai_api_key if api_key is _UNSET else api_key
    if not resolved_key:
        raise ValueError("OPENAI_API_KEY is not configured")

    resolved_base_url = settings.openai_base_url if base_url is _UNSET else base_url
    messages = _fit_prompt(messages, resolved_base_url)
    client = OpenAI(api_key=resolved_key, base_url=resolved_base_url or None)
    kwargs: dict = {
        "model": model or settings.openai_model,
        "messages": messages,
        "max_completion_tokens": settings.openai_max_tokens,
        "temperature": temperature,
    }
    if tools:
        kwargs["tools"] = tools
        kwargs["tool_choice"] = "auto"
    # Local models only. Cloud OpenAI rejects `reasoning_effort` on the
    # gpt-4o family and ignores Ollama's context options.
    limits = local_context_limits(resolved_base_url)
    if limits is not None:
        kwargs["max_completion_tokens"] = min(kwargs["max_completion_tokens"], limits[1])
        extra: dict[str, Any] = {}
        if _thinking_disabled():
            # qwen3's OpenAI-compatible endpoint honors this and skips the
            # hidden reasoning pass. `think: false` only works on Ollama's
            # native API, so it is not sent here.
            extra["reasoning_effort"] = "none"
        if settings.openai_num_ctx > 0:
            extra["options"] = {"num_ctx": settings.openai_num_ctx}
        if extra:
            kwargs["extra_body"] = extra
    for _ in range(5):
        try:
            response = client.chat.completions.create(**kwargs)
            usage = getattr(response, "usage", None)
            if usage:
                record_chat_usage(
                    prompt_tokens=getattr(usage, "prompt_tokens", 0) or 0,
                    completion_tokens=getattr(usage, "completion_tokens", 0) or 0,
                )
            choices = getattr(response, "choices", None) or []
            if not choices or getattr(choices[0], "message", None) is None:
                raise RuntimeError("The local model returned an empty answer.")
            return choices[0].message
        except BadRequestError as exc:
            param = getattr(exc, "param", None) or ""
            message = str(exc)
            if "max_completion_tokens" in message and "max_completion_tokens" in kwargs:
                kwargs["max_tokens"] = kwargs.pop("max_completion_tokens")
                continue
            if param == "temperature" or "'temperature'" in message:
                kwargs.pop("temperature", None)
                continue
            if "reasoning_effort" in message or param == "reasoning_effort":
                # Dropping this flag turns qwen3 thinking back on, and a basic
                # question can then sit for several minutes. Ask Ollama's native
                # API to skip thinking instead.
                native = _native_chat_without_thinking(
                    messages,
                    model=kwargs["model"],
                    temperature=kwargs.get("temperature"),
                    max_tokens=kwargs.get("max_completion_tokens") or kwargs.get("max_tokens"),
                    base_url=resolved_base_url,
                )
                if native is not None:
                    return native
                extra_body = dict(kwargs.get("extra_body") or {})
                extra_body.pop("reasoning_effort", None)
                if extra_body:
                    kwargs["extra_body"] = extra_body
                else:
                    kwargs.pop("extra_body", None)
                continue
            raise
    raise RuntimeError("Could not find compatible parameters for the configured model")


def _native_chat_without_thinking(
    messages: list[dict[str, Any]],
    *,
    model: str,
    temperature: float | None,
    max_tokens: int | None,
    base_url: str | None,
):
    """Call Ollama's native chat API with thinking turned off."""
    if not base_url or not _is_local_endpoint(base_url):
        return None
    import json
    import urllib.request
    from types import SimpleNamespace

    root = base_url.rstrip("/")
    if root.endswith("/v1"):
        root = root[:-3]
    payload = {
        "model": model,
        "messages": messages,
        "stream": False,
        "think": False,
        "options": {},
    }
    if temperature is not None:
        payload["options"]["temperature"] = temperature
    if max_tokens:
        payload["options"]["num_predict"] = max_tokens
    request = urllib.request.Request(
        f"{root}/api/chat",
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=180) as response:
            body = json.loads(response.read().decode())
    except Exception:
        return None
    content = ((body.get("message") or {}).get("content") or "").strip()
    if not content:
        return None
    return SimpleNamespace(content=content, tool_calls=None)


def _chat(
    messages: list[dict[str, str]],
    *,
    temperature: float = 0.35,
    model: str | None = None,
    api_key: str | None = _UNSET,
    base_url: str | None = _UNSET,
) -> str:
    """Call the chat API and return the assistant's text content."""
    message = _create_completion(
        messages, temperature=temperature, model=model, api_key=api_key, base_url=base_url
    )
    return (message.content or "").strip()


def chat_with_tools(
    messages: list[dict[str, Any]],
    tools: list[dict[str, Any]],
    *,
    temperature: float = 0.2,
):
    """Call the chat API with tool/function definitions for the agent loop.

    Returns the raw message object so the caller can inspect `.tool_calls`
    (a list of {id, function: {name, arguments}}) in addition to `.content`.
    Requires a model that supports OpenAI-style tool calling — most current
    Ollama chat models do (qwen2.5, llama3.1+, mistral-nemo, etc.); see
    LOCAL_PROTOTYPE.md for picking one.
    """
    return _create_completion(messages, temperature=temperature, tools=tools)


IMAGE_ANALYSIS_PROMPT = """You are analyzing an image uploaded to a USACE construction-document assistant so it can be searched and reviewed later.

Produce two clearly labeled sections:

1. "TRANSCRIBED TEXT:" — Transcribe ALL visible text verbatim, exactly as written (labels, titles, callouts, dimensions, table cells, stamps, signatures, logos with wordmarks, sheet numbers, revision blocks). Preserve numbers, units, and codes precisely. If there is no readable text, write "(none)".

2. "VISUAL DESCRIPTION:" — Describe what the image shows in detail useful for a construction/engineering review: the type of image (photo, drawing, diagram, chart, logo, screenshot, scanned document), key objects or elements, colors, layout, any branding/logos and their colors/wording, and anything that looks like a defect, condition, or notable detail. If it is a chart or table, summarize the data it conveys.

Be thorough and factual. Do not invent text or details that are not present."""

PDF_OCR_PROMPT = """This is a scanned or image-based page from a USACE construction/engineering document. Transcribe ALL text on the page verbatim, exactly as written.

- Preserve headings, section numbers, lists, and paragraph order.
- Render tables row by row using " | " between cells.
- Keep numbers, units, codes, and references precise.
- Output only the transcribed text — no commentary, no description.
- If the page has no readable text, output nothing."""

IMAGE_MIME_BY_EXT = {
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".png": "image/png",
    ".gif": "image/gif",
    ".webp": "image/webp",
    ".bmp": "image/bmp",
    ".tif": "image/tiff",
    ".tiff": "image/tiff",
}


def _vision_call(data: bytes, mime: str, prompt: str) -> str:
    """Send image bytes + a prompt to the configured vision model.

    Uses OPENAI_VISION_MODEL if set, otherwise OPENAI_MODEL — see the
    OPENAI_VISION_MODEL comment in config.py for why these can need to differ
    (a non-vision local/Ollama chat model silently returns no transcription
    for an image instead of erroring).

    Also supports routing vision calls to an entirely different
    account/endpoint via OPENAI_VISION_API_KEY (+ optional
    OPENAI_VISION_BASE_URL) — e.g. everyday chat against a local Ollama
    model, but vision/OCR against real OpenAI for speed. When
    OPENAI_VISION_API_KEY is set, OPENAI_VISION_BASE_URL defaults to blank
    (real api.openai.com), not whatever OPENAI_BASE_URL points at, since the
    two are typically intentionally different endpoints.

    Returns the model text, or "" if not possible (no key, empty data, or
    model/network error). Callers decide on a fallback.
    """
    vision_key = settings.openai_vision_api_key or settings.openai_api_key
    if not vision_key or not data:
        return ""
    vision_base_url = (
        settings.openai_vision_base_url if settings.openai_vision_api_key else settings.openai_base_url
    )
    b64 = base64.b64encode(data).decode("ascii")
    messages = [
        {
            "role": "user",
            "content": [
                {"type": "text", "text": prompt},
                {"type": "image_url", "image_url": {"url": f"data:{mime};base64,{b64}"}},
            ],
        }
    ]
    try:
        return _chat(
            messages,
            model=settings.openai_vision_model or None,
            api_key=vision_key,
            base_url=vision_base_url,
        )
    except Exception:
        return ""


def describe_image(path: str | Path) -> str:
    """OCR + visual description of an image via the configured vision model."""
    p = Path(path)
    try:
        data = p.read_bytes()
    except OSError:
        return ""
    mime = IMAGE_MIME_BY_EXT.get(p.suffix.lower()) or mimetypes.guess_type(str(p))[0] or "image/png"
    return _vision_call(data, mime, IMAGE_ANALYSIS_PROMPT)


def ocr_image_bytes(data: bytes, mime: str = "image/png") -> str:
    """Verbatim OCR of a rendered page image (used for scanned PDF pages)."""
    return _vision_call(data, mime, PDF_OCR_PROMPT)


def _format_citation_block(citations: list[dict] | None) -> str:
    if not citations:
        return ""
    lines = [
        "Available citations. Cite with markdown links using these exact URLs. "
        "A URL that starts with /download/ opens the document stored on this computer:"
    ]
    for c in citations[:24]:
        label = c.get("label") or c.get("source") or "Source"
        url = c.get("url") or ""
        if url:
            lines.append(f"- [{label}]({url})")
        else:
            lines.append(f"- [{label}]")
    return "\n".join(lines) + "\n\n"


def _history_messages(history: list[dict[str, str]] | None, limit: int = 8) -> list[dict[str, str]]:
    if not history:
        return []
    out: list[dict[str, str]] = []
    for item in history[-limit:]:
        role = item.get("role")
        content = (item.get("content") or item.get("text") or "").strip()
        if role in ("user", "assistant") and content:
            out.append({"role": role, "content": content})
    return out


def generate_general_answer(
    question: str,
    history: list[dict[str, str]] | None = None,
) -> str:
    compliance = question_wants_compliance_review(question)
    drafting = question_wants_drafting_help(question)
    system = _build_system_prompt(grounded=False, compliance_mode=compliance, drafting_mode=drafting)
    temp = 0.2 if compliance else 0.45
    messages = [{"role": "system", "content": system}]
    messages.extend(_history_messages(history))
    messages.append({"role": "user", "content": question})
    return _chat(messages, temperature=temp)


def generate_answer(
    question: str,
    context: str,
    history: list[dict[str, str]] | None = None,
    citations: list[dict] | None = None,
    *,
    has_user_uploads: bool = False,
) -> str:
    compliance = question_wants_compliance_review(question)
    drafting = question_wants_drafting_help(question)
    system = _build_system_prompt(grounded=True, compliance_mode=compliance, drafting_mode=drafting)
    if has_user_uploads and compliance:
        system += _UPLOAD_REVIEW_HINT
    temp = 0.2 if compliance else 0.45
    citation_block = _format_citation_block(citations)
    messages = [{"role": "system", "content": system}]
    messages.extend(_history_messages(history))
    messages.append(
        {
            "role": "user",
            "content": (
                f"{citation_block}"
                f"Context from session uploads and the Document Library:\n\n{context}\n\n---\n\nQuestion: {question}"
            ),
        }
    )
    return _chat(messages, temperature=temp)
