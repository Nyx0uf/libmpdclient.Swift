#!/bin/bash
# Stop: run `make check` (SwiftFormat lint, strict SwiftLint, version check, documentation coverage)
# when Swift files, scripts or the DocC catalog have uncommitted changes.
# On failure, exit 2 so Claude sees the problems and fixes them before ending its turn.
set -u
root="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
input=$(cat)
# Already continuing because of this hook: don't loop.
[[ "$(jq -r '.stop_hook_active // false' <<<"$input")" == "true" ]] && exit 0
cd "$root" || exit 0
git status --porcelain -- '*.swift' 'Scripts' 'Sources/MPDClient/MPDClient.docc' | grep -q . || exit 0
if ! output=$(/usr/bin/make check 2>&1); then
	echo "make check failed. Fix these issues:" >&2
	grep -E 'warning|error|^Sources/|^Tests/' <<<"$output" | head -40 >&2
	exit 2
fi
exit 0
