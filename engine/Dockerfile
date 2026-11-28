# Training Engine job worker. Build from the engine/ folder.
FROM python:3.12-slim
WORKDIR /app
COPY pyproject.toml ./
COPY hyrox_engine ./hyrox_engine
RUN pip install --no-cache-dir ".[worker]"
USER nobody
CMD ["python", "-m", "hyrox_engine", "worker"]
