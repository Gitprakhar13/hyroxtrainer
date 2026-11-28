"""One-line JSON logs on stderr. Cloud Run sends them to Cloud Logging,
which reads `severity` and `message` (so an ERROR shows up as an error)."""

from __future__ import annotations

import json
import sys


def log(severity: str, message: str, **fields) -> None:
    entry = {"severity": severity, "message": message, "component": "hyrox-engine", **fields}
    sys.stderr.write(json.dumps(entry, default=str) + "\n")
    sys.stderr.flush()
