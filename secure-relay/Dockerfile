# secure-relay -- passes Kevin Texts' sealed secure chat messages between
# phones (relay.py). Standard library only, so there is no requirements.txt
# and pip is removed outright.
#
# Build context is this folder:
#   docker build -t secure-relay secure-relay/
FROM python:3.15-alpine@sha256:13776e2caf0d34b5e76aedb7cec8682d4912b694e2cfda15ec7391124c1d211b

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
