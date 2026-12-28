#!/bin/sh
set -eu

usage() {
	printf '%s\n' 'Usage: Scripts/release.sh [--patch] [--dry-run]' >&2
	printf '%s\n' '  Releases the next YEAR.RELEASE version: RELEASE+1, or CURRENT_YEAR.1 in a new year.' >&2
	printf '%s\n' '  --patch    release a bug fix of the current version (YEAR.RELEASE.PATCH+1)' >&2
	printf '%s\n' '  --dry-run  print the version that would be released and change nothing' >&2
	exit 2
}

release_patch=NO
release_dry_run=NO
for release_argument in "$@"; do
	case "$release_argument" in
		--patch) release_patch=YES ;;
		--dry-run) release_dry_run=YES ;;
		*) usage ;;
	esac
done

release_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
version_file="$release_root/Sources/MPDClient/LibMPDClientVersion.swift"
changelog="$release_root/CHANGELOG.md"

/bin/sh "$release_root/Scripts/check-version.sh" >/dev/null

read_component() {
	sed -n "s/^[[:space:]]*public static let $1 = \([0-9][0-9]*\)\$/\1/p" "$version_file"
}

current_year=$(read_component year)
current_release=$(read_component release)
current_patch=$(read_component patch)
current="$current_year.$current_release.$current_patch"
calendar_year=$(date +%Y)

if ! /usr/bin/git -C "$release_root" rev-parse -q --verify "refs/tags/$current" >/dev/null; then
	# The constant names a version that was never tagged (such as the first release): release it as is.
	if [ "$release_patch" = YES ]; then
		printf 'error: %s has not been released yet; release it before a bug fix\n' "$current" >&2
		exit 1
	fi
	next_year=$current_year next_release=$current_release next_patch=$current_patch
elif [ "$release_patch" = YES ]; then
	next_year=$current_year next_release=$current_release next_patch=$((current_patch + 1))
elif [ "$calendar_year" -gt "$current_year" ]; then
	next_year=$calendar_year next_release=1 next_patch=0
else
	next_year=$current_year next_release=$((current_release + 1)) next_patch=0
fi
next="$next_year.$next_release.$next_patch"
if [ "$next_patch" -eq 0 ]; then next_display="$next_year.$next_release"; else next_display="$next"; fi

if [ "$release_dry_run" = YES ]; then
	printf 'Would release libmpdclient.Swift %s (tag %s)\n' "$next_display" "$next"
	exit 0
fi

if [ -n "$(/usr/bin/git -C "$release_root" status --porcelain)" ]; then
	printf '%s\n' 'error: commit or stash local changes before releasing' >&2
	exit 1
fi
if ! grep -q '^## Unreleased$' "$changelog"; then
	printf 'error: %s has no "## Unreleased" section to release\n' "$changelog" >&2
	exit 1
fi
# The Unreleased section must describe something: at least one line before the next heading.
if ! awk '/^## Unreleased$/ { inside = 1; next } /^## / { inside = 0 } inside && NF { found = 1 } END { exit !found }' "$changelog"; then
	printf 'error: the "## Unreleased" section of %s is empty\n' "$changelog" >&2
	exit 1
fi

release_date=$(date +%Y-%m-%d)
release_start=$(/usr/bin/git -C "$release_root" rev-parse HEAD)
release_done=NO
release_scratch=$(mktemp -d)

# Removes the scratch files and, unless the release completed, undoes its edits and commit.
# The working tree was clean at the start, so restoring the two files loses nothing.
finish_release() {
	/bin/rm -rf "$release_scratch"
	if [ "$release_done" = NO ]; then
		/usr/bin/git -C "$release_root" reset -q --soft "$release_start"
		/usr/bin/git -C "$release_root" restore --source="$release_start" --staged --worktree -- "$version_file" "$changelog"
		printf '%s\n' 'error: the release failed; its changes were undone' >&2
	fi
}
trap finish_release EXIT

sed \
	-e "s/^\([[:space:]]*public static let year = \)[0-9][0-9]*\$/\1$next_year/" \
	-e "s/^\([[:space:]]*public static let release = \)[0-9][0-9]*\$/\1$next_release/" \
	-e "s/^\([[:space:]]*public static let patch = \)[0-9][0-9]*\$/\1$next_patch/" \
	"$version_file" >"$release_scratch/version"
/bin/cat "$release_scratch/version" >"$version_file"

awk -v heading="## $next_display ($release_date)" '
	!done && $0 == "## Unreleased" { print; print ""; print heading; done = 1; next }
	{ print }
' "$changelog" >"$release_scratch/changelog"
/bin/cat "$release_scratch/changelog" >"$changelog"

/bin/sh "$release_root/Scripts/check-version.sh" >/dev/null
/usr/bin/git -C "$release_root" add "$version_file" "$changelog"
/usr/bin/git -C "$release_root" commit -q -m "Release libmpdclient.Swift $next_display"
/usr/bin/git -C "$release_root" tag -a "$next" -m "libmpdclient.Swift $next_display"
release_done=YES

printf 'Released libmpdclient.Swift %s locally (tag %s). Publish with:\n' "$next_display" "$next"
printf '  git push && git push origin %s\n' "$next"
