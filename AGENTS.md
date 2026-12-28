# libmpdclient.Swift contributor guidance

A library-only Swift package that implements the MPD client protocol for macOS and iOS 26+. `Package.swift` requires Swift 6.4+ and Swift 6 language mode with `NonisolatedNonsendingByDefault`. Preserve the deployment targets and concurrency settings.

## Architecture

- `Protocol/` is pure and synchronous: command quoting, filter expressions, response parsing. Keep it free of I/O so it stays unit-testable.
- `Transport/` owns sockets. `NetworkTransport` wraps `NWConnection`; cancelling a send or receive cancels the connection, because a partial response would desync the protocol.
- `MPDConnection` runs one exchange at a time (FIFO). A server `ACK` keeps the connection usable; any other failure closes it.
- `MPDClient` sends a command again only when `MPDConnection.closedByServerBeforeReply` shows the server closed the connection without reading it (idle timeout); or when `closedByCancellation` shows another caller's cancellation closed it before the command was sent; never retry anything the server may have run. Per-connection server state (partition, tag types, protocol features) lives in `MPDClient.Session` and is applied in `open(_:session:makeTransport:)`; add any new per-connection setting there. `events(for:)` and `messages(on:)` each use their own connection, built on `dedicatedConnectionStream`, and finish on failure; reconnect policy belongs to the app.
- Add new commands as typed methods in the matching `Client/Commands/MPDClient+<Area>.swift` file, following the [protocol documentation](https://mpd.readthedocs.io/en/latest/protocol.html). When a command or option needs a version above MPD 0.21, say so in the doc comment and call `require(_:for:)` before sending it.
- Keep `Sources/MPDClient/MPDClient.docc/MPDClient.md` listing every public type, and document every parameter once a doc comment has a `- Parameters:` list: DocC warns about partial lists.
- The version constant is `LibMPDClientVersion`: Apple's symbol graph drops types named `MPDClientVersion…` (it treats `<Module>Version…` as generated framework version symbols).
- Use checked `Sendable` values across isolation boundaries; add no `@unchecked Sendable` or unsafe isolation escapes. No UIKit, AppKit or SwiftUI, and no dependencies.
- Document every declaration at every access level with concise `///` comments. Use tabs and the checked-in formatter rules.

## Agent tooling

- Hooks (`.claude/settings.json`): `.claude/hooks/guard.py` blocks `Scripts/release.sh` without `--dry-run` and any change under `~/tools`; `.agents/hooks/build-output.py` trims `swift build`/`swift test`/`xcodebuild` output (it rewrites, never approves); `.claude/hooks/format-swift.sh` formats edited Swift files in `Sources/`, `Tests/` and `Package.swift`; `.claude/hooks/check-on-stop.sh` runs `make check` before a turn ends when Swift files, scripts or the DocC catalog changed.
- Skills: `build` (`.claude/skills/build/scripts/build.sh [--docs] [target...]`) builds SwiftPM and every platform, and the documentation from scratch; `live-test` (`.claude/skills/live-test/scripts/live-test.sh [--simulator DEVICE] [--lan] [--filter TESTS]`) starts throwaway servers, runs the live tests and always cleans up.
- Agents: `static-verifier` runs every check, the unit tests and the builds without editing anything; `mpd-protocol-spec` checks a command's syntax, response and minimum MPD version against the protocol documentation and NEWS before it is added or changed.
- Agents without hooks pipe builds through the filter themselves: `set -o pipefail; <build command> 2>&1 | python3 .agents/hooks/build-output.py --filter`.

## Checks

- `make check` runs SwiftFormat in lint mode, strict SwiftLint, `Scripts/check-version.sh` and `Scripts/doc-coverage.py`; `make format` applies formatting. Build the documentation with `xcodebuild docbuild -scheme libmpdclient.Swift -destination 'generic/platform=macOS'` into a fresh derived data folder (an incremental docbuild hides warnings) and keep it warning-free. In the maintainer's shell, call `/usr/bin/make` and `/bin/rm`, since `make` and `rm` are shadowed.
- `swift test` runs the unit tests, which use `ScriptedTransport` as a fake server. `ClientCommandTests` and `ExtendedCommandTests` drive `MPDClient` through its internal `makeTransport` initializer to check the exact commands it sends; `TransportQueue` hands out one scripted transport per new connection, and `TestSupport.swift` holds the shared helpers.
- Live tests run only when `MPD_TEST_HOST` (and optionally `MPD_TEST_PORT`) are set; prefer the `live-test` skill, which sets them up. A local `mpd` is at `/Users/benjamin/tools/bin/mpd`; run it with a throwaway config (null audio output, temporary music and state paths, a non-default port) and stop it afterwards. That build has no SQLite, so it cannot run sticker tests (`MPD_TEST_STICKER_URI`), and its storage plugins (local, nfs) cannot mount a local path, so mount tests (`MPD_TEST_MOUNT_URI`) need a reachable NFS export. It also lacks Chromaprint, so fingerprint tests (`MPD_TEST_FINGERPRINT_URI`) need another server. Its shell has `noclobber` set: overwrite files with `>|`. Unix socket paths are limited to 104 bytes, so put the test socket at `.build/mpd-test.sock`, not in the scratchpad. Bonjour needs a server reachable on the LAN address, since a service advertised for 127.0.0.1 is scoped to the network interface and never connects; protect such a server with `password` and `default_permissions ""`, and stop it and its `dns-sd -R` advertisement afterwards. See the README for every live-test variable; prefix them with `TEST_RUNNER_` for `xcodebuild test` in the iOS Simulator.
- Build every platform: `xcodebuild -scheme libmpdclient.Swift -destination 'generic/platform=macOS' build`, then the same for `generic/platform=iOS` and `generic/platform=iOS Simulator`.
- Add user-visible changes under `## Unreleased` in `CHANGELOG.md`.
- Releases use calendar versions (`YEAR.RELEASE`, tags `YEAR.RELEASE.PATCH`). Only `Scripts/release.sh` edits `LibMPDClientVersion`; it commits and tags locally and never pushes.

Application launches, commits, and pushes need the user's explicit request. Never claim a build succeeded unless it completed successfully.
