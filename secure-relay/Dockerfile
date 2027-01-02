# secure-relay -- passes Kevin Texts' sealed secure chat messages between
# phones (relay.py). Standard library only, so there is no requirements.txt
# and pip is removed outright.
#
# Build context is this folder:
#   docker build -t secure-relay secure-relay/
FROM python:3.15-alpine@sha256:20a82dbc2783112ddb91d1534603f802d222a3e63e593cd002eb2ac534e70211

RUN apk upgrade --no-cache && pip uninstall -y pip

WORKDIR /app

COPY relay.py mailbox.py sealed_files.py login.py agents.py ./

# Writes only its SQLite file (RELAY_DB), on the mounted volume.
USER 1000:1000
ENV RELAY_HOST=0.0.0.0 \
    RELAY_PORT=9800 \
    RELAY_DB=/data/relay.db \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

CMD ["python", "relay.py"]
