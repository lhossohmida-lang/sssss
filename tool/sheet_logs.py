"""Print recent read-attendance-sheet logs from the directory project (no secrets, no sheet content).

The function logs only failure codes ("Sheet model failed <model> <code> <status>"), so the lines are safe
to show. Needs SUPABASE_ACCESS_TOKEN and DIRECTORY_URL (https://<ref>.supabase.co).
"""

from __future__ import annotations

import datetime as dt
import json
import os
import sys
import urllib.parse
import urllib.request

API = "https://api.supabase.com/v1"
# The shared directory project (DIRECTORY_URL overrides it).
DIRECTORY_REF = "smlygpzdndtousbngdod"

FUNCTION_LOGS = (
    "select datetime(timestamp) as t, event_message from function_logs "
    "where regexp_contains(event_message, 'Sheet|shutdown|wall|WORKER|Memory|CPU|rror') "
    "order by timestamp desc limit 80"
)
EDGE_LOGS = (
    "select datetime(f.timestamp) as t, r.status_code as status, m.execution_time_ms as ms "
    "from function_edge_logs as f cross join unnest(f.metadata) as m "
    "cross join unnest(m.response) as r cross join unnest(m.request) as req "
    "where req.path like '%read-attendance-sheet%' order by f.timestamp desc limit 40"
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
    return status


if __name__ == "__main__":
    sys.exit(main())
