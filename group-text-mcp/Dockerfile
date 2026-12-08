# group-text-mcp -- lets the chat search one group text (server.py). Alpine
# carries no unpinned HIGH findings; pip is removed after the install.
# tzdata: message times are shown in local time.
#
# Build context is this folder:
#   docker build -t group-text-mcp group-text-mcp/
FROM python:3.15-alpine@sha256:20a82dbc2783112ddb91d1534603f802d222a3e63e593cd002eb2ac534e70211

RUN apk upgrade --no-cache && apk add --no-cache tzdata

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt \
 && pip uninstall -y pip

COPY injection_rules.py server.py ./

# Writes only its SQLite file (DB_PATH); the messages folder is mounted read-only.
USER 1000:1000
ENV MCP_HTTP_HOST=0.0.0.0 \
    MCP_HTTP_PORT=9700 \
    PYTHONDONTWRITEBYTECODE=1

CMD ["python", "server.py"]
