# libmpdclient.Swift contributor guidance

A library-only Swift package that implements the MPD client protocol for macOS and iOS 26+. `Package.swift` requires Swift 6.4+ and Swift 6 language mode with `NonisolatedNonsendingByDefault`. Preserve the deployment targets and concurrency settings.

## Architecture

- `Protocol/` is pure and synchronous: command quoting, filter expressions, response parsing. Keep it free of I/O so it stays unit-testable.
- `Transport/` owns sockets. `NetworkTransport` wraps `NWConnection`; cancelling a send or receive cancels the connection, because a partial response would desync the protocol.
- `MPDConnection` runs one exchange at a time (FIFO). A server `ACK` keeps the connection usable; any other failure closes it.
- `MPDClient` never retries a command automatically. `events(for:)` and `messages(on:)` each use their own connection, built on `dedicatedConnectionStream`, and finish on failure; reconnect policy belongs to the app.
- Add new commands as typed methods in `MPDClient+Commands.swift`, grouped by `MARK` section, following the [protocol documentation](https://mpd.readthedocs.io/en/latest/protocol.html). Note the minimum MPD version in the doc comment when it is above 0.21.
- Use checked `Sendable` values across isolation boundaries; add no `@unchecked Sendable` or unsafe isolation escapes. No UIKit, AppKit or SwiftUI, and no dependencies.
- Document every declaration at every access level with concise `///` comments. Use tabs and the checked-in formatter rules.

## Checks

- `make check` runs SwiftFormat in lint mode and strict SwiftLint; `make format` applies formatting. In the maintainer's shell, call `/usr/bin/make` and `/bin/rm`, since `make` and `rm` are shadowed.
- `swift test` runs the unit tests, which use `ScriptedTransport` as a fake server. `ClientCommandTests` drives `MPDClient` through its internal `makeTransport` initializer to check the exact commands it sends.
- Live tests run only when `MPD_TEST_HOST` (and optionally `MPD_TEST_PORT`) are set. A local `mpd` is at `/Users/benjamin/tools/bin/mpd`; run it with a throwaway config (null audio output, temporary music and state paths, a non-default port) and stop it afterwards. That build has no SQLite, so it cannot run sticker tests (`MPD_TEST_STICKER_URI`), and its storage plugins (local, nfs) cannot mount a local path, so mount tests (`MPD_TEST_MOUNT_URI`) need a reachable NFS export. It also lacks Chromaprint, so fingerprint tests (`MPD_TEST_FINGERPRINT_URI`) need another server. Its shell has `noclobber` set: overwrite log files with `>|`.
- Build every platform: `xcodebuild -scheme libmpdclient.Swift -destination 'generic/platform=macOS' build`, then the same for `generic/platform=iOS` and `generic/platform=iOS Simulator`.
- Add user-visible changes under `## Unreleased` in `CHANGELOG.md`.

Application launches, commits, and pushes need the user's explicit request. Never claim a build succeeded unless it completed successfully.
