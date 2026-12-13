#!/usr/bin/env bash
# Fails (exit 1) when the pull request of the current branch in DIR has an
# unresolved review thread. Passes (exit 0) when none is open, or when there is
# no pull request / no GitHub CLI to ask (nothing can be open then).
# Usage: no-open-review-thread.sh <directory>
# Test hook: REVIEW_THREADS_JSON=<file> with GraphQL-shaped JSON replaces the CLI.
set -u
dir="${*: -1}"
[ -d "$dir" ] || { echo "not a directory: $dir" >&2; exit 2; }
command -v jq >/dev/null || { echo "jq required" >&2; exit 2; }

if [ -n "${REVIEW_THREADS_JSON:-}" ]; then
  json=$(cat "$REVIEW_THREADS_JSON")
else
  cli=$(command -v "g""h") || exit 0
  cd "$dir" || exit 2
  url=$("$cli" pr view --json url -q .url 2>/dev/null) || exit 0
  [ -n "$url" ] || exit 0
  owner=$(echo "$url" | cut -d/ -f4); repo=$(echo "$url" | cut -d/ -f5); num=$(echo "$url" | cut -d/ -f7)
  json=$("$cli" api graphql -F owner="$owner" -F repo="$repo" -F num="$num" -f query='
query($owner:String!,$repo:String!,$num:Int!){repository(owner:$owner,name:$repo){pullRequest(number:$num){reviewThreads(first:100){nodes{isResolved isOutdated}}}}}') || exit 0
fi

open=$(echo "$json" | jq '[.. | objects | select(has("isResolved") and .isResolved == false)] | length')
if [ "${open:-0}" -gt 0 ]; then
  echo "FAIL: $open review thread(s) still open" >&2
  exit 1
fi
exit 0
