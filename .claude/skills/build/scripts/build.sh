#!/bin/bash
# Build libmpdclient.Swift with SwiftPM and with Xcode for macOS, iOS and the iOS Simulator.
# Usage: build.sh [--docs] [target...]   targets: swiftpm macOS iOS iOS-Simulator (default: all)
#   --docs  also build the DocC documentation from scratch and report its warnings.
# Prints per target its exit status followed by the unique error and warning lines.
# Full logs are in $BUILD_DIR/build-<target>.log.
set -u
root="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/../../../.." && pwd)}"
BUILD_DIR="${BUILD_DIR:-${TMPDIR:-/tmp}/libmpdclient-build}"
mkdir -p "$BUILD_DIR"
cd "$root" || exit 1

docs=NO
targets=()
for argument in "$@"; do
	case "$argument" in
		--docs) docs=YES ;;
		*) targets+=("$argument") ;;
	esac
done
[[ ${#targets[@]} -eq 0 ]] && targets=(swiftpm macOS iOS iOS-Simulator)

report() {
	local name=$1 code=$2 log=$3
	echo "$name exit=$code (log: $log)"
	grep -E '(error|warning): ' "$log" | grep -v -e 'ld: warning' -e 'appintentsmetadataprocessor' | sed -E 's/ \(in target .*//' | sort -u
}

status=0
for target in "${targets[@]}"; do
	log="$BUILD_DIR/build-$target.log"
	case "$target" in
		swiftpm)
			swift build --build-tests >"$log" 2>&1
			;;
		macOS | iOS | iOS-Simulator)
			xcodebuild -scheme libmpdclient.Swift -destination "generic/platform=${target//-/ }" \
				-derivedDataPath "$BUILD_DIR/DerivedData" build >"$log" 2>&1
			;;
		*)
			echo "unknown target $target (expected swiftpm, macOS, iOS or iOS-Simulator)" >&2
			status=2
			continue
			;;
	esac
	code=$?
	report "$target" "$code" "$log"
	[[ $code -ne 0 ]] && status=$code
done

if [[ $docs == YES ]]; then
	# An incremental docbuild skips unchanged symbols and hides their warnings, so start from scratch.
	/bin/rm -rf "$BUILD_DIR/Docs"
	log="$BUILD_DIR/build-docs.log"
	xcodebuild docbuild -scheme libmpdclient.Swift -destination 'generic/platform=macOS' \
		-derivedDataPath "$BUILD_DIR/Docs" >"$log" 2>&1
	code=$?
	report docs "$code" "$log"
	archive=$(find "$BUILD_DIR/Docs" -name 'MPDClient.doccarchive' -maxdepth 6 | head -n 1)
	[[ -n "$archive" ]] && echo "documentation archive: $archive"
	[[ $code -ne 0 ]] && status=$code
fi
exit $status
