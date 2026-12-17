---
name: build
description: Build libmpdclient.Swift with SwiftPM and for macOS, iOS and the iOS Simulator, and optionally its DocC documentation, then report errors and warnings. Use after changing Swift code or doc comments, before committing, or whenever asked to build or compile. Does not run tests.
---

# Build libmpdclient.Swift

Run the build script from the repository root (the Xcode builds take a minute or two, so run it in the background if the turn has other work):

```bash
.claude/skills/build/scripts/build.sh
```

It runs `swift build --build-tests`, then builds the `libmpdclient.Swift` scheme for `generic/platform=macOS`, `generic/platform=iOS` and `generic/platform=iOS Simulator`, and prints for each its exit status followed by the unique `error:` / `warning:` lines. Pass targets to build only some of them, e.g. `build.sh swiftpm iOS`.

Add `--docs` after changing doc comments, public API or `Sources/MPDClient/MPDClient.docc`: it rebuilds the DocC documentation from scratch (an incremental docbuild hides warnings) and reports DocC warnings such as missing parameter documentation or unresolved symbol links.

## Notes

- DerivedData goes to `$BUILD_DIR` (default `$TMPDIR/libmpdclient-build`), so it never touches the user's Xcode DerivedData. Set `BUILD_DIR` to a scratchpad folder if one is available.
- The package is not code-signed, so no signing flags are needed.

## Reading the result

- Done means **exit=0 for every target and no warnings**, including DocC warnings when `--docs` is used. Swift 6 strict concurrency warnings are failures to fix.
- If a line points at a file you did not touch, check the full log (path printed per target) before assuming it is pre-existing.

## After building

Also run `/usr/bin/make check` (SwiftFormat lint, strict SwiftLint, version check, documentation coverage) and `swift test`. Use `/usr/bin/make`, not `make`, which is shadowed in this shell. To exercise a real server, use the `live-test` skill.
