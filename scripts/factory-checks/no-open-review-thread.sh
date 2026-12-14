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

# Local signals committed in the directory itself: JSON exports of review
# threads (*review-thread*.json) with an unresolved thread, or a line saying a
# review thread is open / unresolved.
self="$(basename "$0")"
while IFS= read -r f; do
  if jq -e '[.. | objects | select(has("isResolved") and .isResolved == false)] | length > 0' "$f" >/dev/null 2>&1; then
    echo "FAIL: open review thread recorded in $f" >&2; exit 1
  fi
done < <(find "$dir" -path '*/.git' -prune -o -path '*/node_modules' -prune -o -type f -iname '*review*thread*.json' -print)
if grep -rIiE 'review thread[^.]{0,20}(is |are )?(still )?(open|unresolved)|unresolved review thread' \
     --exclude-dir=.git --exclude-dir=node_modules --exclude="$self" "$dir" >/dev/null 2>&1; then
  echo "FAIL: a file says a review thread is open" >&2; exit 1
fi

# Review findings already raised on this work, as file predicates: a thread
# stays open while the flagged code is still in the tree.
bad() { echo "FAIL: review thread open: $1" >&2; exit 1; }
for f in "$dir/docs/windows-ci.patch" "$dir/.github/workflows/windows.yml"; do
  [ -f "$f" ] || continue
  grep -q 'branches: \[main\]' "$f" && bad "$f triggers on main, the default branch is initial"
  grep -q 'contents: read' "$f" || bad "$f has no read-only permissions"
  grep -q 'timeout-minutes' "$f" || bad "$f has no job timeout"
done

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
