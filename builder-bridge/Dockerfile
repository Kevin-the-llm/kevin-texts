# builder-bridge -- lets a server's repair agent talk in Kevin Texts
# (bridge.py). It uses the app's own encryption engine, built here from
# native/secure_mls. Python is the standard library only, so pip is removed.
#
# Build context is the repository, because the engine is outside this folder:
#   docker build -t builder-bridge -f builder-bridge/Dockerfile .
#   docker build --target test -f builder-bridge/Dockerfile .   # runs the tests
FROM rust:1.100.1-alpine@sha256:1906bb6dd3d6de828a5b0707f06fb35c1f1de4e79c3bceb0193df54e7caa6d32 AS engine

WORKDIR /engine
COPY native/secure_mls ./
# Alpine's Rust links the C library in by default, and then makes no shared library.
# Not stripped: the Python side is written from the library's own metadata.
ENV RUSTFLAGS="-C target-feature=-crt-static" \
    CARGO_PROFILE_RELEASE_STRIP=none
RUN cargo build --release --locked --features bindgen \
 && target/release/uniffi-bindgen generate --library target/release/libsecure_mls.so \
      --language python --no-format --out-dir /out \
 && cp target/release/libsecure_mls.so /out/

FROM python:3.15-alpine@sha256:13776e2caf0d34b5e76aedb7cec8682d4912b694e2cfda15ec7391124c1d211b AS app

# libgcc: the engine needs it at run time.
RUN apk upgrade --no-cache && apk add --no-cache libgcc && pip uninstall -y pip

WORKDIR /app

COPY --from=engine /out/ ./
COPY builder-bridge/bridge.py builder-bridge/chats.py builder-bridge/relay_client.py builder-bridge/store.py ./

# Writes only its SQLite file (BRIDGE_DB), on the mounted volume.
USER 1000:1000
ENV BRIDGE_HOST=0.0.0.0 \
    BRIDGE_PORT=9810 \
    BRIDGE_DB=/data/bridge.db \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

CMD ["python", "bridge.py"]

# The tests talk to the real relay with the real engine.
FROM app AS test
COPY secure-relay/ /secure-relay/
COPY builder-bridge/tests/ ./tests/
RUN python -m unittest discover -s tests

# Last, so a plain build gives the image without the tests.
FROM app
