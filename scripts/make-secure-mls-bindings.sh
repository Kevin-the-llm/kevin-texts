#!/usr/bin/env bash
# make-secure-mls-bindings.sh -- write the Kotlin side of the MLS engine
# (android/app/src/main/kotlin/uniffi/secure_mls/secure_mls.kt) from the Rust
# in native/secure_mls. Run it after changing what the Rust exports, and
# commit the result. --check fails if the committed file is out of date.
#
#   ./scripts/make-secure-mls-bindings.sh [--check]
set -euo pipefail

crate_directory="native/secure_mls"
bindings_file="android/app/src/main/kotlin/uniffi/secure_mls/secure_mls.kt"

# The host's own build of the library: the bindings come from its metadata.
host_library() {
  if [ "$(uname)" = "Darwin" ]; then
    echo "target/debug/libsecure_mls.dylib"
  else
    echo "target/debug/libsecure_mls.so"
  fi
}

main() {
  cd "$(dirname "$0")/.."
  local output_directory
  output_directory=$(mktemp -d)
  (
    cd "$crate_directory"
    cargo build --locked --quiet
    cargo run --locked --quiet --features bindgen --bin uniffi-bindgen -- \
      generate --library "$(host_library)" --language kotlin --no-format \
      --out-dir "$output_directory"
  )
  local generated="$output_directory/uniffi/secure_mls/secure_mls.kt"
  if [ "${1:-}" = "--check" ]; then
    if ! cmp -s "$generated" "$bindings_file"; then
      echo "$bindings_file is out of date: run scripts/make-secure-mls-bindings.sh" >&2
      exit 1
    fi
    echo "Secure chat bindings are up to date."
  else
    mkdir -p "$(dirname "$bindings_file")"
    cp "$generated" "$bindings_file"
    echo "Wrote $bindings_file"
  fi
  rm -rf "$output_directory"
}

main "$@"
