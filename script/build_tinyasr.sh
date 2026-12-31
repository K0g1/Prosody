#!/usr/bin/env bash
# Fetch only pinned runtime sources. No model weights or build-time crates.
set -euo pipefail
cd "$(dirname "$0")/.."
rev=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
command -v cargo >/dev/null || { echo 'Install stable Rust with cargo to build TinyASR.' >&2; exit 1; }
out="$PWD/.build/tinyasr"
mkdir -p "$out"
if [[ -s "$out/libtinyasr.a" && -f "$out/revision" && $(<"$out/revision") == "$rev-$(uname -m)" ]]; then exit 0; fi
src=$(mktemp -d "$out/source.XXXXXXXX")
trap 'rm -rf "$src"' EXIT
git init -q "$src"
git -C "$src" remote add origin https://github.com/dkaraush/tinyasr.git
git -C "$src" config remote.origin.promisor true
git -C "$src" config remote.origin.partialclonefilter blob:none
git -C "$src" sparse-checkout init --cone
git -C "$src" sparse-checkout set src include
git -C "$src" -c remote.origin.promisor=true -c remote.origin.partialclonefilter=blob:none fetch --quiet --depth=1 --filter=blob:none origin "$rev"
git -C "$src" checkout -q --detach FETCH_HEAD
[[ $(git -C "$src" rev-parse HEAD) == "$rev" ]]
export RUSTFLAGS="--remap-path-prefix=$src=/tinyasr --remap-path-prefix=$HOME=/build"
cmp "$src/include/tinyasr.h" Sources/CTinyASR/include/tinyasr.h
export MACOSX_DEPLOYMENT_TARGET=15.0
cargo build --manifest-path "$src/Cargo.toml" --offline --release --features c-api
mv "$src/target/release/libtinyasr.a" "$out/libtinyasr.a"
printf '%s\n' "$rev-$(uname -m)" > "$out/revision"
