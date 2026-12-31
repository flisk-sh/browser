#!/bin/sh
# Speaks a request and checks what Control would do with it, on a fake page. Needs the internet.
#   sh mac/voice-test.sh [--replay | --claude] [--times 3] [--voice Daniel] [--say "open maps dot google dot com"]
set -e
cd "$(dirname "$0")"
out="${OUT:-build/voice}"
mkdir -p "$out"
swiftc -swift-version 5 ControlTypes.swift ControlModel.swift ControlLoop.swift ControlGate.swift ControlInstant.swift \
  ControlVoice.swift ControlClaude.swift ControlProviders.swift ControlAccounts.swift ControlVoicePack.swift ControlLocalVoice.swift voice-test/main.swift -o "$out/voice-test"
exec "$out/voice-test" "$@"
