# Training Engine job worker. Build from the engine/ folder.
# Default: HTTP mode for Cloud Run (POST /drain). Override CMD with
# ["python", "-m", "hyrox_engine", "worker"] for an always-on poller.
FROM python:3.12-slim
WORKDIR /app
COPY pyproject.toml ./
COPY hyrox_engine ./hyrox_engine
RUN pip install --no-cache-dir ".[worker]"
USER nobody
CMD ["python", "-m", "hyrox_engine", "serve"]
