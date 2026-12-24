#!/bin/sh
# Builds one image per server part. With --push it also pushes them, tagged
# with the version given, to the GitHub Container Registry.
#   scripts/build-images.sh 1.2.0          build only
#   scripts/build-images.sh 1.2.0 --push   build and push
# A push also lists each image as NAME@sha256:DIGEST in pushed-images.txt,
# for the release job that signs their build provenance.
set -e
cd "$(dirname "$0")/.."

version="$1"
push_flag="$2"
registry="ghcr.io/kevin-the-llm"
services="secure-relay link-peek group-text-mcp builder-bridge"

if [ -z "$version" ]; then
    echo "usage: $0 VERSION [--push]"
    exit 2
fi

# Adds the image just pushed, by its registry digest, to pushed-images.txt.
# printf is needed: a bare {{.Manifest.Digest}} makes buildx ignore --format.
record_digest() {
    digest=$(docker buildx imagetools inspect --format '{{printf "%s" .Manifest.Digest}}' "$1")
    echo "${1%:*}@$digest" >> pushed-images.txt
}

# The folder an image is built from. The bridge also needs native/secure_mls.
build_context() {
    if [ "$1" = "builder-bridge" ]; then
        echo "."
    else
        echo "$1"
    fi
}

# The name and tag an image gets. The bridge is a tag in the relay's package:
# the registry refused the release workflow a new package of its own.
image_name() {
    if [ "$1" = "builder-bridge" ]; then
        echo "$registry/secure-relay:builder-bridge-$version"
    else
        echo "$registry/$1:$version"
    fi
}

if [ "$push_flag" = "--push" ]; then
    rm -f pushed-images.txt
fi

for service in $services; do
    image=$(image_name "$service")
    echo "Building $image"
    # The source label links the package to this repo on GitHub.
    docker build --pull --tag "$image" \
        --label "org.opencontainers.image.source=https://github.com/kevin-the-llm/kevin-texts" \
        --label "org.opencontainers.image.licenses=Apache-2.0" \
        --file "$service/Dockerfile" \
        "$(build_context "$service")"
    if [ "$push_flag" = "--push" ]; then
        docker push "$image"
        record_digest "$image"
    fi
done
