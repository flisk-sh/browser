#!/bin/sh
# Builds the browser, launches it with BROWSER_SELFTEST=1, waits for the in-app checks to finish, prints the log,
# and exits nonzero on any FAIL (or when the run never finishes). Checks live in SelfTest.swift.
set -e
cd "$(dirname "$0")"
LOG="$HOME/Library/Application Support/browser/selftest.log"
LOCK="$HOME/Library/Application Support/browser/selftest.lock"
TIMEOUT=${SELFTEST_TIMEOUT:-900}
mkdir -p "$(dirname "$LOG")"
# one run at a time: a second run would share the log and the app would be launched twice
waited=0
until mkdir "$LOCK" 2>/dev/null; do
  waited=$((waited + 1))
  [ "$waited" -gt 600 ] && { echo "selftest: another run holds $LOCK for 10 min; remove it if no run is active"; exit 2; }
  sleep 1
done
trap 'rmdir "$LOCK" 2>/dev/null' EXIT
sh build.sh
rm -f "$LOG"
# BROWSER_SELFTEST_ONLY=<id prefix> runs one area only, e.g. BROWSER_SELFTEST_ONLY=passkeys sh selftest.sh
open -n --env BROWSER_SELFTEST=1 --env BROWSER_PASSKEY_TEST=1 --env BROWSER_SELFTEST_ONLY="${BROWSER_SELFTEST_ONLY:-}" "$PWD/build/browser.app"
i=0
until [ -f "$LOG" ] && grep -q '^END ' "$LOG"; do
  i=$((i + 1))
  if [ "$i" -gt "$TIMEOUT" ]; then
    echo "selftest: no END line in $LOG after ${TIMEOUT}s"
    [ -f "$LOG" ] && cat "$LOG"
    exit 2
  fi
  sleep 1
done
cat "$LOG"
if grep -q '^FAIL ' "$LOG"; then
  echo "selftest: FAILED ($(grep -c '^FAIL ' "$LOG") check(s))"
  exit 1
fi
echo "selftest: all checks passed ($(grep -c '^SKIP ' "$LOG") skipped, not pressed)"
