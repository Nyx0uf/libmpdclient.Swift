---
name: live-test
description: Run the live tests against throwaway MPD servers that the script starts and stops itself, on macOS and optionally in the iOS Simulator and over Bonjour on the LAN. Use after changing the transport, connection, client, or any command, before committing protocol changes, or when asked to test against a real server.
---

# Live tests against a real MPD

Run from the repository root:

```bash
.claude/skills/live-test/scripts/live-test.sh
```

The script starts `~/tools/bin/mpd` (override with `MPD=...`) with a temporary configuration, adds one silent song (`album/tone.wav`), runs `swift test --filter LiveServerTests` with the `MPD_TEST_*` variables set, then always stops the server and deletes its files, even when tests fail. The server listens on `127.0.0.1:6612` and on the Unix socket `.build/mpd-test.sock`, with a null audio output and a 3-second `connection_timeout`, so the idle-reconnection test runs too.

Options:
- `--simulator "iPhone 17"`: also runs the whole suite in that iOS Simulator with `xcodebuild test`, passing the variables as `TEST_RUNNER_MPD_TEST_*`. Pick a device from `xcrun simctl list devices available`; xcodebuild boots a clone, so the device stays as it was.
- `--lan`: also starts a second server on the machine's LAN address (port 6613), advertised over Bonjour with `dns-sd -R`, protected by a random password and `default_permissions ""` so other machines on the network cannot run any command. It enables the Bonjour and password test. A service advertised for `127.0.0.1` never connects (Network.framework scopes it to the interface where it was found), which is why this needs the LAN address. Use it only when the change touches endpoints, the transport or authentication.
- `--filter`: a narrower `swift test` filter, such as `LiveServerTests/editsQueuePlaylistsAndDatabase`.

## Reading the result

- Every test must pass. `managesStickers`, `mountsStorage` and `readsFingerprint` are skipped with the local mpd, which is built without SQLite and Chromaprint and cannot mount local paths; they need `MPD_TEST_STICKER_URI`, `MPD_TEST_MOUNT_URI` or `MPD_TEST_FINGERPRINT_URI` and a server that supports them (see the README). Say they were skipped rather than claiming those features were tested.
- On a start failure the script prints the server log.
- The tests change the throwaway server only (queue, playlists, options, partitions). Never point the `MPD_TEST_*` variables at the user's own server, since `editsQueuePlaylistsAndDatabase` clears its queue.
