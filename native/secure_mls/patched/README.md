# Patched crates

`hpke-rs-libcrux/` is hpke-rs-libcrux 0.7.0 from crates.io (MPL-2.0), unchanged
except for one line in `Cargo.toml`: its `libcrux-kem` pin moves from `=0.0.9`
to `=0.0.10`.

Why: libcrux-kem 0.0.9 panics when it decodes an X-Wing public key shorter than
1184 bytes (RUSTSEC-2026-0331), and a key package from another phone is
attacker-controlled input. openmls_libcrux_crypto 0.4.0 needs hpke-rs-libcrux
0.7, and 0.7.0 pins the old libcrux-kem, so there is no released fix for the
openmls 0.9 line.

Drop this folder and the `[patch.crates-io]` entry in `../Cargo.toml` when
moving to openmls_libcrux_crypto 0.5 (hpke-rs-libcrux 0.8, libcrux-kem 0.0.11).
