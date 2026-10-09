# Production image: slim, non-root, no build tools at runtime.
FROM python:3.12-slim AS build
WORKDIR /app
COPY pyproject.toml README.md ./
COPY app ./app
RUN pip install --no-cache-dir --prefix=/install ".[postgres]"

FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 TIJORI_ENVIRONMENT=production
RUN useradd --create-home --uid 10001 tijori
WORKDIR /app
COPY --from=build /install /usr/local
COPY app ./app
USER tijori
EXPOSE 8000
# TIJORI_JWT_SECRET, TIJORI_DATABASE_URL (postgresql+psycopg://...) and TIJORI_CORS_ORIGINS must be
# provided at runtime; the app refuses to start without them.
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers"]
