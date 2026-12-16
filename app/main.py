"""Retired Project SPK entry point. The original APIs are in Git history."""

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse, PlainTextResponse

app = FastAPI(title="Project SPK (retired)", docs_url=None, redoc_url=None, openapi_url=None)


@app.middleware("http")
async def retirement_notice(request: Request, _call_next):
    # Keep only a liveness signal for Docker/Railway. Do not initialize the
    # legacy scheduler, load credentials, or open document/usage stores.
    if request.url.path == "/health" and request.method in {"GET", "HEAD"}:
        return JSONResponse({"status": "retired"}, headers={"Cache-Control": "no-store"})

    return PlainTextResponse(
        "Project SPK has been retired.\n",
        status_code=410,
        headers={"Cache-Control": "no-store"},
    )
