#!/bin/sh
# Runs the tests of the server parts in the Python image they ship in.
#   scripts/test-servers.sh
set -e
cd "$(dirname "$0")/.."

python_image=$(awk '/^FROM python:/ {print $2}' secure-relay/Dockerfile)

for service in secure-relay link-peek group-text-mcp; do
    echo "Testing $service"
    docker run --rm --volume "$PWD/$service:/src" --workdir /src "$python_image" \
        python -m unittest discover -s tests
done

# The bridge's tests need the encryption engine, so its Dockerfile runs them.
echo "Testing builder-bridge"
docker build --target test --file builder-bridge/Dockerfile .
