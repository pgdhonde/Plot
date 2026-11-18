# Production image: slim, non-root, no build tools at runtime.
# Base image pinned by digest (ADR-010); Dependabot proposes updates.
FROM python:3.12-slim@sha256:a0f57064cbdcd6285fa45f51237ab0b35ea8ebaed06a1f5973e89e19dfb86704 AS build
WORKDIR /app
COPY pyproject.toml README.md requirements.lock ./
COPY app ./app
# Exact versions with checksums (ADR-010), then the app without re-resolving.
RUN pip install --no-cache-dir --prefix=/install --require-hashes -r requirements.lock  && pip install --no-cache-dir --prefix=/install --no-deps .

FROM python:3.12-slim@sha256:a0f57064cbdcd6285fa45f51237ab0b35ea8ebaed06a1f5973e89e19dfb86704
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 TIJORI_ENVIRONMENT=production
RUN useradd --create-home --uid 10001 tijori
# Take Debian's latest security fixes for the base packages (e.g. apt 3.0.4
# for CVE-2026-109518), so the image scan isn't blocked by fixed CVEs.
RUN apt-get update && apt-get upgrade -y && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=build /install /usr/local
COPY app ./app
# The website release (ADR-008), placed by the deploy step; see web_dist/README.md.
COPY web_dist ./web_dist
ENV TIJORI_WEB_ROOT=/app/web_dist
USER tijori
EXPOSE 8000
# TIJORI_JWT_SECRET, TIJORI_CONSENT_SUBJECT_SECRET, TIJORI_DATABASE_URL (postgresql+psycopg://...) and TIJORI_CORS_ORIGINS must be
# provided at runtime; the app refuses to start without them.
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers"]
