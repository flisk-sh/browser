#!/bin/sh
# Builds the speech library (flisk-sh/control docs/adr/0020) into build/tinyasr/<arch>/libtinyasr.a, from one pinned commit. Needs Rust.
#   mac/tinyasr.sh [arm64|x86_64]
set -eu
cd "$(dirname "$0")"
arch="${1:-$(uname -m)}"
commit=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
target="$([ "$arch" = arm64 ] && echo aarch64 || echo x86_64)-apple-darwin"
src=build/tinyasr/src; out="build/tinyasr/$arch"
[ -f "$out/libtinyasr.a" ] && [ "$(cat "$out/commit" 2> /dev/null)" = "$commit" ] && exit 0
command -v cargo > /dev/null || { echo "Rust is missing (https://rustup.rs): the app is built without its own speech model."; exit 0; }
mkdir -p "$src" "$out" build/tinyasr/include
if [ "$(git -C "$src" rev-parse HEAD 2> /dev/null || true)" != "$commit" ]; then
  [ -d "$src/.git" ] || git init -q "$src"
  # GitHub drops a download now and then: three tries before the build is called broken.
  for try in 1 2 3; do
    git -C "$src" fetch -q --depth 1 https://github.com/dkaraush/tinyasr "$commit" && break
    [ "$try" = 3 ] && exit 1
    sleep "${TINYASR_PAUSE:-10}"
  done
  git -C "$src" checkout -q "$commit"
fi
command -v rustup > /dev/null && rustup target add "$target" > /dev/null
MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --features c-api --target "$target" --manifest-path "$src/Cargo.toml"
cp "$src/target/$target/release/libtinyasr.a" "$out/libtinyasr.a"
cp "$src/include/tinyasr.h" module.modulemap build/tinyasr/include/
echo "$commit" > "$out/commit"
