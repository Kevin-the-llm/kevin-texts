# link-peek -- finds the place or the website preview behind a link for Kevin
# Texts (server.py, website.py). Standard library only, so pip is removed outright.
#
# Build context is this folder:
#   docker build -t link-peek link-peek/
FROM python:3.15-alpine@sha256:13776e2caf0d34b5e76aedb7cec8682d4912b694e2cfda15ec7391124c1d211b

RUN apk upgrade --no-cache && pip uninstall -y pip

WORKDIR /app

COPY server.py website.py ./

# Writes nothing: run it with a read-only root filesystem.
USER 1000:1000
ENV PORT=9910 \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

CMD ["python", "server.py"]
