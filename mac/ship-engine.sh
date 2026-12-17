#!/bin/sh
# Copies the Bun engine and the package.json it reads into <Resources>, so an app copied out of the checkout still works.
# Files are listed on purpose: a checkout can hold shell history under engine/vendor/zdot, which must never ship.
set -e
RES=${1:?usage: ship-engine.sh <Resources dir>}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
rm -rf "$RES/engine"; mkdir -p "$RES/engine/vendor/zdot"
cp "$ROOT"/engine/*.ts "$RES/engine/"; rm "$RES"/engine/*.test.ts
cp -R "$ROOT/engine/vendor/term.html" "$ROOT/engine/vendor/term-boot.js" "$ROOT/engine/vendor/xterm" "$RES/engine/vendor/"
for f in .zshenv .zprofile .zshrc .zlogin; do cp "$ROOT/engine/vendor/zdot/$f" "$RES/engine/vendor/zdot/"; done
cp "$ROOT/package.json" "$RES/"
