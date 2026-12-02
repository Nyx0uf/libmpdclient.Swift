#!/bin/sh
set -eu

# Verifies LibMPDClientVersion against the repository's YEAR.RELEASE.PATCH tags.
# The constant may equal the newest tag (between releases) or exceed it (release prepared),
# but never fall behind it, and a tagged HEAD must carry exactly the constant's version.

version_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
version_file="$version_root/Sources/MPDClient/LibMPDClientVersion.swift"

read_component() {
	component=$(sed -n "s/^[[:space:]]*public static let $1 = \([0-9][0-9]*\)\$/\1/p" "$version_file")
	if [ -z "$component" ]; then
		printf 'error: %s: cannot read LibMPDClientVersion.%s\n' "$version_file" "$1" >&2
		exit 1
	fi
	printf '%s\n' "$component"
}

version_year=$(read_component year)
version_release=$(read_component release)
version_patch=$(read_component patch)
version="$version_year.$version_release.$version_patch"

if [ "$version_year" -lt 2000 ] || [ "$version_release" -lt 1 ]; then
	printf 'error: LibMPDClientVersion %s: the year must have four digits and the release starts at 1\n' "$version" >&2
	exit 1
fi

# Source archives have no history to compare against.
if ! /usr/bin/git -C "$version_root" rev-parse --git-dir >/dev/null 2>&1; then
	printf 'LibMPDClientVersion %s (no git history; tags not checked)\n' "$version"
	exit 0
fi

version_tags=$(/usr/bin/git -C "$version_root" tag --list | grep -E '^[0-9]{4}\.[0-9]+\.[0-9]+$' || true)
latest_tag=$(printf '%s\n' "$version_tags" | sed '/^$/d' | sort -t . -k 1,1n -k 2,2n -k 3,3n | tail -n 1)
if [ -n "$latest_tag" ]; then
	newest=$(printf '%s\n%s\n' "$latest_tag" "$version" | sort -t . -k 1,1n -k 2,2n -k 3,3n | tail -n 1)
	if [ "$newest" != "$version" ]; then
		printf 'error: LibMPDClientVersion %s is older than the newest tag %s\n' "$version" "$latest_tag" >&2
		exit 1
	fi
fi

head_tags=$(/usr/bin/git -C "$version_root" tag --points-at HEAD | grep -E '^[0-9]{4}\.[0-9]+\.[0-9]+$' || true)
for head_tag in $head_tags; do
	if [ "$head_tag" != "$version" ]; then
		printf 'error: HEAD is tagged %s but LibMPDClientVersion is %s\n' "$head_tag" "$version" >&2
		exit 1
	fi
done

printf 'LibMPDClientVersion %s (newest tag: %s)\n' "$version" "${latest_tag:-none}"
