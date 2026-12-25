"""A small Gemini client for Vertex AI, with no dependencies beyond the
standard library (the engine stays dependency free).

On Cloud Run it signs in as the service's own Google identity through the
metadata server, so there is no API key. Settings (environment):

    GEMINI_MODEL      default gemini-3.5-flash
    GEMINI_LITE_MODEL a cheaper model for the bulk writing (session details)
                      and the weekly review; default: the same as GEMINI_MODEL
    GEMINI_LOCATION   default global; us keeps the processing in the United States
    GEMINI_PROJECT    default: GOOGLE_CLOUD_PROJECT, else the metadata server's
    GEMINI_DISABLED   1 turns the AI step off (the rule plan is used)
    GEMINI_BUDGET_S   seconds a plan may spend on Gemini before the rule plan
                      is used instead (default 110: the app waits 150 s)

Every call asks for JSON that matches a response schema, so the answer can
be parsed and checked without guessing.
"""

from __future__ import annotations

import json
import os
import threading
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, field, replace

from .log import log

METADATA = "http://metadata.google.internal/computeMetadata/v1"
DEFAULT_MODEL = "gemini-3.5-flash"


class GeminiError(RuntimeError):
    pass


def _metadata(path: str) -> str:
    req = urllib.request.Request(f"{METADATA}/{path}", headers={"Metadata-Flavor": "Google"})
    with urllib.request.urlopen(req, timeout=5) as r:
        return r.read().decode()


@dataclass
class _Token:
    value: str = ""
    expires_at: float = 0.0


@dataclass
class Usage:
    calls: int = 0
    input_tokens: int = 0
    output_tokens: int = 0  # the answer
    thinking_tokens: int = 0  # billed at the output price too

    def to_dict(self) -> dict:
        return {"calls": self.calls, "input_tokens": self.input_tokens, "output_tokens": self.output_tokens,
                "thinking_tokens": self.thinking_tokens}

    def add(self, other: "Usage") -> None:
        self.calls += other.calls
        self.input_tokens += other.input_tokens
        self.output_tokens += other.output_tokens
        self.thinking_tokens += other.thinking_tokens


@dataclass
class GeminiClient:
    model: str = DEFAULT_MODEL
    lite_model: str | None = None  # None: use `model` everywhere
    location: str = "global"
    project: str | None = None
    timeout_s: float = 120.0
    usage: Usage = field(default_factory=Usage)
    _token: _Token = field(default_factory=_Token)
    _lock: threading.Lock = field(default_factory=threading.Lock, repr=False)

    @classmethod
    def from_env(cls) -> "GeminiClient | None":
        """None when the AI step is turned off or there is no project to
        bill (local runs and tests); off_reason() says why."""
        client, _ = cls.from_env_with_reason()
        return client

    @classmethod
    def from_env_with_reason(cls) -> "tuple[GeminiClient | None, str | None]":
        if os.environ.get("GEMINI_DISABLED") == "1":
            return None, "GEMINI_DISABLED=1 is set"
        project = os.environ.get("GEMINI_PROJECT") or os.environ.get("GOOGLE_CLOUD_PROJECT")
        if not project:
            try:
                project = _metadata("project/project-id")
            except OSError as exc:
                return None, f"no GEMINI_PROJECT and no metadata server ({type(exc).__name__})"
        return cls(model=os.environ.get("GEMINI_MODEL", DEFAULT_MODEL),
                   lite_model=os.environ.get("GEMINI_LITE_MODEL") or None,
                   location=os.environ.get("GEMINI_LOCATION", "global"), project=project), None

    def for_job(self) -> "GeminiClient":
        """The same client and sign-in, counting one job's tokens only."""
        return replace(self, usage=Usage())

    def ping(self) -> dict:
        """A tiny real call per model, for the deploy check: proves the API
        is on, the service account may call it and the model names are right."""
        ok = all(bool(self.generate_json(
            "Answer with JSON only.", "Reply with ok set to true.",
            {"type": "OBJECT", "properties": {"ok": {"type": "BOOLEAN"}}, "required": ["ok"]},
            temperature=0, max_output_tokens=256, thinking_budget=0, lite=lite).get("ok"))
            for lite in ([False, True] if self.lite_model else [False]))
        return {"ok": ok, "model": self.model, "lite_model": self.lite_model, "location": self.location,
                "project": self.project}

    def url(self, model: str) -> str:
        if self.location == "global":
            host = "aiplatform.googleapis.com"
        elif self.location in ("us", "eu"):  # Processed inside that area only.
            host = f"aiplatform.{self.location}.rep.googleapis.com"
        else:
            host = f"{self.location}-aiplatform.googleapis.com"
        return (f"https://{host}/v1/projects/{self.project}/locations/{self.location}"
                f"/publishers/google/models/{model}:generateContent")

    def _access_token(self) -> str:
        with self._lock:
            return self._access_token_locked()

    def _access_token_locked(self) -> str:
        if self._token.value and time.time() < self._token.expires_at - 60:
            return self._token.value
        data = json.loads(_metadata("instance/service-accounts/default/token"))
        self._token = _Token(data["access_token"], time.time() + int(data.get("expires_in", 300)))
        return self._token.value

    def generate_json(self, system: str, prompt: str, schema: dict, *, temperature: float = 0.4,
                      max_output_tokens: int = 32768, thinking_budget: int | None = 1024,
                      deadline: float | None = None, lite: bool = False, step: str = "other") -> dict:
        """deadline: a time.monotonic() value; the call (with its retries)
        gives up with GeminiError when it passes. lite: use the cheaper
        model, when there is one. step: what the call is for, in the log."""
        model = self.lite_model if lite and self.lite_model else self.model
        body = {
            "systemInstruction": {"parts": [{"text": system}]},
            "contents": [{"role": "user", "parts": [{"text": prompt}]}],
            "generationConfig": {
                "temperature": temperature,
                "maxOutputTokens": max_output_tokens,
                "responseMimeType": "application/json",
                "responseSchema": schema,
            },
        }
        if thinking_budget is not None:
            body["generationConfig"]["thinkingConfig"] = {"thinkingBudget": thinking_budget}
        used = Usage()
        start = time.monotonic()
        try:
            return parse_response(self._post(model, body, deadline), used)
        finally:
            # Tokens are paid for even when the answer can't be used.
            with self._lock:
                self.usage.add(used)
            log("INFO", "Gemini call", step=step, model=model, seconds=round(time.monotonic() - start, 1),
                answered=used.calls > 0, input_tokens=used.input_tokens, output_tokens=used.output_tokens,
                thinking_tokens=used.thinking_tokens)

    def _post(self, model: str, body: dict, deadline: float | None = None) -> dict:
        data = json.dumps(body).encode()
        last: Exception | None = None
        for attempt in range(3):
            timeout = self.timeout_s
            if deadline is not None:
                timeout = min(timeout, deadline - time.monotonic())
                if timeout < 3:
                    raise GeminiError(f"Gemini out of time (last error: {last})")
            req = urllib.request.Request(self.url(model), data=data, method="POST", headers={
                "Authorization": f"Bearer {self._access_token()}",
                "Content-Type": "application/json",
            })
            try:
                with urllib.request.urlopen(req, timeout=timeout) as r:
                    return json.loads(r.read().decode())
            except urllib.error.HTTPError as exc:
                last = exc
                # Rate limits and server errors are worth one more try.
                if exc.code not in (429, 500, 502, 503, 504):
                    detail = exc.read().decode(errors="replace")[:300]
                    raise GeminiError(f"Gemini HTTP {exc.code}: {detail}") from exc
            except (urllib.error.URLError, TimeoutError, OSError) as exc:
                last = exc
            pause = 2 * 2 ** attempt
            if deadline is not None and time.monotonic() + pause + 3 > deadline:
                break
            time.sleep(pause)
        raise GeminiError(f"Gemini unavailable: {last}")


def parse_response(raw: dict, usage: Usage | None = None) -> dict:
    """The JSON object in the first candidate's text (thought parts skipped)."""
    if usage is not None:
        meta = raw.get("usageMetadata") or {}
        usage.calls += 1
        usage.input_tokens += int(meta.get("promptTokenCount") or 0)
        usage.output_tokens += int(meta.get("candidatesTokenCount") or 0)
        usage.thinking_tokens += int(meta.get("thoughtsTokenCount") or 0)
    candidates = raw.get("candidates") or []
    if not candidates:
        reason = (raw.get("promptFeedback") or {}).get("blockReason", "no candidates")
        raise GeminiError(f"Gemini returned nothing: {reason}")
    cand = candidates[0]
    parts = (cand.get("content") or {}).get("parts") or []
    text = "".join(p.get("text", "") for p in parts if not p.get("thought"))
    if not text:
        raise GeminiError(f"Gemini returned no text (finish reason {cand.get('finishReason')})")
    try:
        out = json.loads(text)
    except json.JSONDecodeError as exc:
        raise GeminiError(f"Gemini returned invalid JSON (finish reason {cand.get('finishReason')})") from exc
    if not isinstance(out, dict):
        raise GeminiError("Gemini returned JSON that is not an object")
    return out
