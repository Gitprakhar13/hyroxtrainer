"""Health answers (injuries, limits, age, height, weight, sex) are encrypted
in the database: AES-256-GCM with a key made for each person from
HEALTH_DATA_KEY. The Core API writes the same format (api/src/healthBox.ts);
change both together.

Without HEALTH_DATA_KEY (local runs) they are stored as they are. Needs the
cryptography package, which comes with the worker extra.
"""

from __future__ import annotations

import base64
import json
import os

PREFIX = "v1."
HEALTH_FIELDS = ("constraints", "athlete")


class HealthKeyMissing(RuntimeError):
    """The answers are encrypted and this process has no key. The job is
    retried, since a deploy with the key fixes it."""


def _master() -> bytes | None:
    value = (os.environ.get("HEALTH_DATA_KEY") or "").strip()
    if not value:
        return None
    key = bytes.fromhex(value)
    if len(key) != 32:
        raise RuntimeError("HEALTH_DATA_KEY must be 64 hex characters")
    return key


def _cipher(master: bytes, user_id):
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    from cryptography.hazmat.primitives.kdf.hkdf import HKDF
    info = f"hyrox-health-v1:{str(user_id).lower()}".encode()
    return AESGCM(HKDF(algorithm=hashes.SHA256(), length=32, salt=b"", info=info).derive(master))


def seal_request(request: dict, user_id) -> dict:
    """The plan request with its health answers encrypted into health_enc."""
    master = _master()
    health = {k: request[k] for k in HEALTH_FIELDS if k in request}
    if master is None or not any(health.values()):
        return request
    nonce = os.urandom(12)
    sealed = nonce + _cipher(master, user_id).encrypt(nonce, json.dumps(health).encode(), None)
    rest = {k: v for k, v in request.items() if k not in HEALTH_FIELDS}
    return {**rest, "health_enc": PREFIX + base64.b64encode(sealed).decode()}


def open_request(request: dict | None, user_id) -> dict | None:
    """The other way round. Requests stored before encryption pass through."""
    if not request or "health_enc" not in request:
        return request
    master = _master()
    if master is None:
        raise HealthKeyMissing("HEALTH_DATA_KEY is not set, and this plan's health answers are encrypted")
    sealed = request["health_enc"]
    if not sealed.startswith(PREFIX):
        raise RuntimeError("Unknown health_enc format")
    raw = base64.b64decode(sealed[len(PREFIX):])
    health = json.loads(_cipher(master, user_id).decrypt(raw[:12], raw[12:], None))
    return {**{k: v for k, v in request.items() if k != "health_enc"}, **health}


def seal_stored(conn, limit: int = 200) -> int:
    """Encrypt the answers of plans stored before encryption, some at a time."""
    if _master() is None:
        return 0
    with conn.transaction(), conn.cursor() as cur:
        cur.execute("""select id, user_id, request from plans.plans
                        where coalesce(request -> 'athlete', '{}') <> '{}' or coalesce(request -> 'constraints', '{}') <> '{}'
                        limit %s for update skip locked""", (limit,))
        rows = cur.fetchall()
        for plan_id, user_id, request in rows:
            cur.execute("update plans.plans set request = %s::jsonb where id = %s",
                        (json.dumps(seal_request(request, user_id)), plan_id))
    return len(rows)
