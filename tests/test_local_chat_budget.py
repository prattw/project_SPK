"""Local-model prompt budgeting: don't overflow a 4096-token Ollama window."""

from __future__ import annotations

from app.config import settings
from app.context_budget import pack_chunks_for_llm
from app.llm import _chat, _fit_prompt, local_context_char_budget, local_context_limits


def test_ordinary_usace_question_does_not_run_submittal_searches():
    from app.regulatory_retrieval import library_subqueries

    queries = library_subqueries(
        "Summarize USACE guidance on sustainability and energy efficiency in facilities."
    )
    assert queries == [
        "Summarize USACE guidance on sustainability and energy efficiency in facilities."
    ]


def test_submittal_question_keeps_the_spec_searches():
    from app.regulatory_retrieval import library_subqueries

    queries = library_subqueries("What are the submittal requirements for resilient flooring?")
    assert any("submittal" in query.lower() for query in queries[1:])


def test_ungrounded_prompt_does_not_ask_for_invented_citations():
    from app.llm import _build_system_prompt

    text = _build_system_prompt(grounded=False, compliance_mode=False, drafting_mode=False)
    assert "cite publication numbers from general knowledge" not in text
    assert "Do not cite documents" in text


def test_cloud_endpoint_is_not_treated_as_local():
    assert local_context_limits(None) is None
    assert local_context_limits("") is None
    assert local_context_limits("https://api.openai.com/v1") is None


def test_local_window_leaves_room_for_the_answer(monkeypatch):
    monkeypatch.setattr(settings, "openai_max_tokens", 4096)
    monkeypatch.setattr(settings, "openai_num_ctx", 0)
    prompt_chars, completion = local_context_limits("http://127.0.0.1:11434/v1")
    # 4096-token default, a quarter reserved for the answer, ~3 chars/token.
    assert completion == 1024
    assert prompt_chars < 4096 * 3
    assert prompt_chars > 6000


def test_fit_prompt_keeps_the_question_and_drops_passages():
    question = "Why is the sky blue?"
    huge = "ER 1110-2-1913 seepage criteria. " * 2000
    messages = [
        {"role": "system", "content": "Cite publications when you use them."},
        {
            "role": "user",
            "content": f"Context:\n\n{huge}\n\n---\n\nQuestion: {question}",
        },
    ]
    fitted = _fit_prompt(messages, "http://127.0.0.1:11434/v1")
    budget, _ = local_context_limits("http://127.0.0.1:11434/v1")
    total = sum(len(m["content"]) for m in fitted)
    assert total <= budget
    assert question in fitted[-1]["content"]
    assert "omitted to fit the local model's context window" in fitted[-1]["content"]
    # Cloud prompts are not trimmed.
    assert _fit_prompt(messages, "") is messages


def test_pack_respects_a_small_budget_even_with_reserved_library_chunks():
    chunks = [
        {
            "source": f"ER_{i}.pdf",
            "text": "requirement text " * 80,
            "upload_origin": "library",
            "score": 1.0,
            "page_start": 1,
        }
        for i in range(20)
    ]
    context, selected, _ = pack_chunks_for_llm(
        chunks,
        min_library_chunks=12,
        char_budget=2500,
    )
    assert len(context) <= 2500
    assert len(selected) < 12


def test_local_call_disables_thinking_and_caps_answer_tokens(monkeypatch):
    monkeypatch.setattr(settings, "openai_api_key", "ollama")
    monkeypatch.setattr(settings, "openai_base_url", "http://127.0.0.1:11434/v1")
    monkeypatch.setattr(settings, "openai_model", "qwen3:8b")
    monkeypatch.setattr(settings, "openai_max_tokens", 4096)
    monkeypatch.setattr(settings, "openai_num_ctx", 0)
    monkeypatch.setattr(settings, "local_model_think", "auto")
    captured: dict = {}

    class _Message:
        content = "The sky is blue because of scattering."

    class _Choice:
        message = _Message()

    class _Response:
        choices = [_Choice()]
        usage = None

    class _Completions:
        def create(self, **kwargs):
            captured.update(kwargs)
            return _Response()

    class _Chat:
        completions = _Completions()

    class _Client:
        def __init__(self, **kwargs):
            self.chat = _Chat()

    monkeypatch.setattr("app.llm.OpenAI", _Client)
    answer = _chat(
        [{"role": "user", "content": "Why is the sky blue?"}],
        temperature=0.2,
    )
    assert answer.startswith("The sky is blue")
    assert captured["max_completion_tokens"] == 1024
    assert captured["extra_body"]["reasoning_effort"] == "none"
    assert "options" not in captured["extra_body"]


def test_cloud_call_does_not_send_ollama_options(monkeypatch):
    monkeypatch.setattr(settings, "openai_api_key", "sk-test")
    monkeypatch.setattr(settings, "openai_base_url", "")
    monkeypatch.setattr(settings, "openai_max_tokens", 4096)
    monkeypatch.setattr(settings, "local_model_think", "auto")
    captured: dict = {}

    class _Message:
        content = "ok"

    class _Choice:
        message = _Message()

    class _Response:
        choices = [_Choice()]
        usage = None

    class _Completions:
        def create(self, **kwargs):
            captured.update(kwargs)
            return _Response()

    class _Chat:
        completions = _Completions()

    class _Client:
        def __init__(self, **kwargs):
            self.chat = _Chat()

    monkeypatch.setattr("app.llm.OpenAI", _Client)
    assert _chat([{"role": "user", "content": "hello"}], temperature=0.2) == "ok"
    assert captured["max_completion_tokens"] == 4096
    assert "extra_body" not in captured
    assert local_context_char_budget() is None


def test_explicit_num_ctx_is_forwarded(monkeypatch):
    monkeypatch.setattr(settings, "openai_api_key", "ollama")
    monkeypatch.setattr(settings, "openai_base_url", "http://127.0.0.1:11434/v1")
    monkeypatch.setattr(settings, "openai_max_tokens", 4096)
    monkeypatch.setattr(settings, "openai_num_ctx", 8192)
    monkeypatch.setattr(settings, "local_model_think", "on")
    captured: dict = {}

    class _Message:
        content = "ok"

    class _Choice:
        message = _Message()

    class _Response:
        choices = [_Choice()]
        usage = None

    class _Completions:
        def create(self, **kwargs):
            captured.update(kwargs)
            return _Response()

    class _Chat:
        completions = _Completions()

    class _Client:
        def __init__(self, **kwargs):
            self.chat = _Chat()

    monkeypatch.setattr("app.llm.OpenAI", _Client)
    _chat([{"role": "user", "content": "hello"}], temperature=0.2)
    # Thinking left on: no reasoning_effort. Larger window is actually requested.
    assert "reasoning_effort" not in captured.get("extra_body", {})
    assert captured["extra_body"]["options"]["num_ctx"] == 8192
    assert captured["max_completion_tokens"] == 2048
