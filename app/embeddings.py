from __future__ import annotations

_DISABLED = "OpenAI and Voyage embeddings are disabled: Project SPK has been retired."


def embed_texts(texts: list[str]) -> list[list[float]]:
    if not texts:
        return []
    raise RuntimeError(_DISABLED)


def embed_query(text: str) -> list[float]:
    raise RuntimeError(_DISABLED)
