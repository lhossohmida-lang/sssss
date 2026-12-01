"""Give sqlite3 native asset downloads a fresh GitHub redirect cache key in CI."""

from __future__ import annotations

import argparse
import os
import re
from pathlib import Path


ROOT_PUBSPEC = Path(__file__).resolve().parents[1] / "pubspec.yaml"
URL_PATTERN = re.compile(r'(?m)^(\s*url_pattern:\s*")([^"]+)(")\s*$')


def configured_text(text: str, run_id: str, attempt: str) -> str:
    match = URL_PATTERN.search(text)
    if match is None:
        raise RuntimeError("sqlite3 url_pattern is missing from the workspace pubspec")

    url = match.group(2)
    if "?codex=" not in url:
        raise RuntimeError("sqlite3 url_pattern has no cache-buster query marker")
    base = url.split("?codex=", maxsplit=1)[0]
    updated = f"{base}?codex={run_id}-{attempt}-$RELEASE_TAG-$FILENAME"
    return text[: match.start(2)] + updated + text[match.end(2) :]


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    run_id = os.environ.get("GITHUB_RUN_ID")
    attempt = os.environ.get("GITHUB_RUN_ATTEMPT", "1")
    if not run_id or not run_id.isdigit() or not attempt.isdigit():
        raise SystemExit("GITHUB_RUN_ID and GITHUB_RUN_ATTEMPT must be numeric")

    original = ROOT_PUBSPEC.read_bytes().decode("utf-8")
    updated = configured_text(original, run_id, attempt)
    if args.dry_run:
        match = URL_PATTERN.search(updated)
        assert match is not None
        print(match.group(2))
        return

    ROOT_PUBSPEC.write_bytes(updated.encode("utf-8"))
    print("Configured a run-specific sqlite3 asset URL cache key.")


if __name__ == "__main__":
    main()
