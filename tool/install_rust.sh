#!/bin/sh
# Installs the Rust toolchain and cargo-ndk that build the secure chat engine
# (native/secure_mls) for the phone chips, and prints the folder to put
# first on PATH. rustup-init is checked against its published sha256.
#
#   tool/install_rust.sh
set -eu
rustup_init_url=https://static.rust-lang.org/rustup/archive/1.29.3/x86_64-unknown-linux-gnu/rustup-init
rustup_init_sha256=b1c8cb14e30889e7e2999e6b69e62d9e9b9ffc0f4df8180564d306d9680e6c55
rust_version=1.100.1
cargo_ndk_version=4.1.2

download_folder=$(mktemp -d)
curl -fsSL --retry 3 -o "$download_folder/rustup-init" "$rustup_init_url" >&2
echo "$rustup_init_sha256  $download_folder/rustup-init" | sha256sum -c - >&2
chmod +x "$download_folder/rustup-init"
"$download_folder/rustup-init" -y --no-modify-path --profile minimal --default-toolchain "$rust_version" >&2
rm -rf "$download_folder"

"$HOME/.cargo/bin/rustup" target add aarch64-linux-android x86_64-linux-android >&2
"$HOME/.cargo/bin/cargo" install cargo-ndk --version "$cargo_ndk_version" --locked >&2
echo "$HOME/.cargo/bin"
