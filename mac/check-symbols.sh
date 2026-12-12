#!/bin/sh
# Ratchet: every SF Symbol name passed to an icon API in mac/*.swift must be a symbol the system knows.
# A name that is not a symbol draws nothing, silently (ipad.and.iphone and bubble.left.and.magnifyingglass were both like this).
# Scans the argument positions only: symbol:, systemSymbolName:, sym(, setSymbol(, row(, cmd(. Needs macOS (uses NSImage).
set -e
cd "$(dirname "$0")"
names=$(cat *.swift | perl -0ne '
  while (/(?:symbol:\s*|systemSymbolName:\s*|sym\(|setSymbol\()\s*"([a-z][a-z0-9.]*)"/g) { print "$1\n" }
  while (/\brow\(\s*"([a-z][a-z0-9.]*)"/g) { print "$1\n" }
  while (/\bcmd\(\s*"[^"]*"\s*,\s*(?:L\([^)]*\)|"[^"]*")\s*,\s*"([a-z][a-z0-9.]*)"/g) { print "$1\n" }' | sort -u)
src=$(mktemp "${TMPDIR:-/tmp}/check-symbols.XXXXXX.swift")
trap 'rm -f "$src"' EXIT
{
  echo 'import Cocoa'
  echo 'let names: [String] = ['
  for n in $names; do echo "  \"$n\","; done
  echo ']'
  echo 'var bad = 0'
  echo 'for n in names where NSImage(systemSymbolName: n, accessibilityDescription: nil) == nil { print("MISSING SF Symbol: \(n)"); bad += 1 }'
  echo 'print("checked \(names.count) symbol names, \(bad) missing")'
  echo 'exit(bad == 0 ? 0 : 1)'
} > "$src"
xcrun swift "$src"
