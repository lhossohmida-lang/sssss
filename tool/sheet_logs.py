"""Print recent read-attendance-sheet logs, the Gemini models the key can use, and a short probe of the defaults.

No secrets and no sheet content are printed.

The function logs only failure codes ("Sheet model failed <model> <code> <status>"), so the lines are safe
to show. Needs SUPABASE_ACCESS_TOKEN and DIRECTORY_URL (https://<ref>.supabase.co).
"""

from __future__ import annotations

import datetime as dt
import json
import os
import sys
import time
import urllib.parse
import urllib.request

API = "https://api.supabase.com/v1"
# The shared directory project (DIRECTORY_URL overrides it).
DIRECTORY_REF = "smlygpzdndtousbngdod"

FUNCTION_LOGS = (
    "select timestamp, severity_text, event_message from logs "
    "where source = 'function_logs' "
    "and match(event_message, 'Sheet|shutdown|wall|WORKER|Memory|CPU|rror') "
    "order by timestamp desc limit 80"
)
EDGE_LOGS = (
    "select timestamp, log_attributes['response.status_code'] as status, "
    "log_attributes['execution_time_ms'] as ms, log_attributes['request.path'] as path from logs "
    "where source = 'function_edge_logs' and position(log_attributes['request.path'], 'read-attendance-sheet') > 0 "
    "order by timestamp desc limit 40"
)


def query(ref: str, token: str, sql: str) -> list[dict]:
    end = dt.datetime.now(dt.timezone.utc)
    start = end - dt.timedelta(hours=23)
    params = urllib.parse.urlencode({
        "sql": sql,
        "iso_timestamp_start": start.strftime("%Y-%m-%dT%H:%M:%S.000Z"),
        "iso_timestamp_end": end.strftime("%Y-%m-%dT%H:%M:%S.000Z"),
    })
    request = urllib.request.Request(
        f"{API}/projects/{ref}/analytics/endpoints/logs?{params}",
        headers={"Authorization": f"Bearer {token}", "User-Agent": "school-sheet-logs"},
    )
    with urllib.request.urlopen(request, timeout=30) as response:
        payload = json.loads(response.read().decode("utf-8"))
    if payload.get("error"):
        raise RuntimeError(json.dumps(payload["error"])[:500])
    return payload.get("result") or []


PROBE_MODELS = (
    ("gemini-3.5-flash-lite", {"thinkingLevel": "low"}),
    ("gemini-3.5-flash-lite", {"thinkingLevel": "minimal"}),
    ("gemini-3.1-flash-lite", {"thinkingLevel": "minimal"}),
    ("gemini-3.1-flash-lite", {"thinkingLevel": "low"}),
    ("gemini-flash-lite-latest", {"thinkingLevel": "minimal"}),
    ("gemini-3-flash-preview", {"thinkingLevel": "minimal"}),
    ("gemini-3.5-flash", {"thinkingLevel": "minimal"}),
    ("gemini-3.5-flash-lite", {"thinkingLevel": "minimal"}),
    ("gemini-3.1-flash-lite", {"thinkingLevel": "minimal"}),
)


def probe(key: str, model: str, thinking: dict | None) -> str:
    """Status of a tiny generateContent call, with Google's error status and message start."""
    body = json.dumps({
        "contents": [{"role": "user", "parts": [{"text": "Reply with the word ok."}]}],
        "generationConfig": {"temperature": 0, "maxOutputTokens": 2000, "responseMimeType": "application/json",
                             **({"thinkingConfig": thinking} if thinking else {})},
    }).encode("utf-8")
    started = time.monotonic()
    request = urllib.request.Request(
        f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent",
        data=body,
        headers={"x-goog-api-key": key, "Content-Type": "application/json", "User-Agent": "school-sheet-logs"},
    )
    try:
        with urllib.request.urlopen(request, timeout=40) as response:
            payload = json.loads(response.read().decode("utf-8"))
        candidate = (payload.get("candidates") or [{}])[0]
        return f"200 finish={candidate.get('finishReason')} {time.monotonic() - started:.1f}s"
    except Exception as error:  # noqa: BLE001 - report the status only
        detail = error.read().decode("utf-8", "replace") if hasattr(error, "read") else str(error)
        try:
            info = json.loads(detail).get("error", {})
            return f"{getattr(error, 'code', '')} {info.get('status', '')} {str(info.get('message', ''))[:160]}"
        except ValueError:
            return f"{getattr(error, 'code', '')} {detail[:160]}"


def main() -> int:
    token = os.environ.get("SUPABASE_ACCESS_TOKEN", "").strip()
    url = os.environ.get("DIRECTORY_URL", "").strip()
    ref = urllib.parse.urlparse(url).hostname.split(".")[0] if url else DIRECTORY_REF
    if not token or not ref:
        print("missing SUPABASE_ACCESS_TOKEN or DIRECTORY_URL")
        return 1
    status = 0
    for title, sql in (("edge (status, ms)", EDGE_LOGS), ("function logs", FUNCTION_LOGS)):
        print(f"== {title}")
        try:
            for row in query(ref, token, sql):
                print(" | ".join(str(v) for v in row.values()))
        except Exception as error:  # noqa: BLE001 - report and continue
            detail = error.read().decode("utf-8", "replace")[:500] if hasattr(error, "read") else str(error)
            print(f"query failed: {error} {detail}")
            status = 1
    key = os.environ.get("GEMINI_API_KEY", "").strip()
    if key:
        print("== gemini models (generateContent)")
        try:
            request = urllib.request.Request(
                "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000",
                headers={"x-goog-api-key": key, "User-Agent": "school-sheet-logs"},
            )
            with urllib.request.urlopen(request, timeout=30) as response:
                models = json.loads(response.read().decode("utf-8")).get("models") or []
            for model in models:
                if "generateContent" in (model.get("supportedGenerationMethods") or []):
                    print(model.get("name", ""))
            print("== gemini probe (one-word text request per model)")
            for name, thinking in PROBE_MODELS:
                print(name, thinking, probe(key, name, thinking))
        except Exception as error:  # noqa: BLE001 - report and continue
            detail = error.read().decode("utf-8", "replace")[:300] if hasattr(error, "read") else ""
            print(f"list models failed: {error} {detail}")
            status = 1
    return status


if __name__ == "__main__":
    sys.exit(main())
