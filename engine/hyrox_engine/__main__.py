"""Command line entry for job workers and manual runs.

    python -m hyrox_engine generate < request.json > plan.json
    python -m hyrox_engine targets 5400 racer
    python -m hyrox_engine worker [--once]   # needs DATABASE_URL and psycopg
    python -m hyrox_engine serve             # HTTP drain endpoint (Cloud Run)
"""

from __future__ import annotations

import json
import sys

from .generator import generate_plan
from .requests import parse_request
from .targets import segment_targets


def main(argv: list[str]) -> int:
    if len(argv) >= 2 and argv[1] == "generate":
        req = parse_request(json.load(sys.stdin))
        json.dump(generate_plan(req).to_dict(), sys.stdout, indent=2)
        sys.stdout.write("\n")
        return 0
    if len(argv) == 4 and argv[1] == "targets":
        json.dump(segment_targets(int(argv[2]), argv[3]).to_dict(), sys.stdout, indent=2)
        sys.stdout.write("\n")
        return 0
    if len(argv) >= 2 and argv[1] == "worker":
        from .worker import main as worker_main
        return worker_main(argv[2:])
    if len(argv) >= 2 and argv[1] == "serve":
        from .worker import serve
        return serve(argv[2:])
    sys.stderr.write(__doc__ or "")
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
