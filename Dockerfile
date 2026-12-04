FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    LIQUID_HOST=0.0.0.0 \
    LIQUID_PORT=8080 \
    LIQUID_DB=/data/database/liquid.db \
    LIQUID_UPLOADS=/data/upload \
    LIQUID_WEB_ROOT=/app/web

WORKDIR /app

ARG PIP_INDEX_URL=https://pypi.org/simple
COPY server/requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir -i "$PIP_INDEX_URL" -r /app/requirements.txt

COPY server/app /app/app
COPY server/run.py /app/run.py
COPY build/web /app/web

RUN chmod -R a+rX /app && mkdir -p /data/database /data/upload

EXPOSE 8080
VOLUME ["/data"]

HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/api/health', timeout=2)"

CMD ["python", "run.py"]
