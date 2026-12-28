# libmpdclient.Swift

A native Swift client for the [Music Player Daemon](https://www.musicpd.org/) protocol, for iOS and macOS apps.
It is a rewrite in the spirit of [libmpdclient](https://github.com/MusicPlayerDaemon/libmpdclient), built on
Network.framework and Swift concurrency, with no C code and no dependencies.

- Swift 6 language mode, strict concurrency, `NonisolatedNonsendingByDefault`
- macOS 26 and iOS 26
- TCP, Unix sockets (macOS) and Bonjour endpoints
- The whole MPD 0.24 client protocol, with typed methods and a clear error when the server is too old for a command

## Usage

```swift
import MPDClient

let client = MPDClient(host: "music.local", password: nil)

let status = try await client.status()
if status.state != .play {
	try await client.play()
}

let songs = try await client.search(.tag(.artist, .contains, "coltrane"), sort: MPDSort(.date), window: 0..<50)
try await client.add(songs.map(\.uri))

let cover = try await client.albumArt(for: songs[0].uri)

for try await changed in client.events() {
	if changed.contains(.player) {
		print(try await client.status())
	}
}
```

Partitions, tag types and protocol features are per connection on the server. `MPDClient` remembers the values set
in its `Configuration` or with `switchPartition(to:)`, `setTagTypes(_:)` and `setProtocolFeatures(_:)`, and applies
them again after reconnecting; restart `events(for:)` after switching partitions. Requesting only the tags an app
shows (`tagTypes: [.title, .artist, .album]`) makes large listings much smaller.

Methods that need a newer server than the one connected throw `MPDError.unsupportedByServer` without sending
anything; `supports(_:)` checks a version up front.

Stickers need a `sticker_file` in the server configuration (and an MPD built with SQLite). Mounting needs the `simple`
database plugin with a `cache_directory`, and a network storage URI such as `nfs://` or `smb://`.

Subscriptions to message channels also belong to a connection, so `messages(on:)` opens its own subscribed
connection, like `events(for:)`:

```swift
for try await message in client.messages(on: ["now-playing"]) {
	print(message.channel, message.text)
}
try await client.sendMessage("hello", to: "now-playing")
```

`fingerprint(for:)` needs an MPD built with Chromaprint.

Every command can also be sent directly with `execute(_:)` and `executeList(_:)`:

```swift
let response = try await client.execute(MPDCommand("sticker", "get", "song", uri, "rating"))
```

The `close` command is `disconnect()`. Full API documentation builds with `xcodebuild docbuild`.

## Design

| Layer | Type | Role |
| --- | --- | --- |
| Transport | `MPDTransport`, `NetworkTransport` | Byte stream over `NWConnection` |
| Protocol | `MPDCommand`, `MPDFilter`, `MPDResponseParser` | Quoting, filter expressions, incremental parsing of lines, `ACK`s and binary payloads |
| Connection | `MPDConnection` (actor) | One protocol session; serializes commands, command lists |
| Client | `MPDClient` (actor) | Connects on demand, authenticates, reconnects after failures, typed API, `idle` event stream on a separate connection |

MPD closes connections that stay idle longer than its `connection_timeout` (60 seconds by default). When that
happens, the next command is sent again on a new connection, since the server never read it. A command is never
repeated when the server may have run it: after any other connection failure the call throws, and the next call
reconnects.

Long `add([uris])` lists are split into command lists below MPD's 2 MiB `max_command_list_size`, and `queue()`
fetches the queue in pages to stay below its 8 MiB output buffer. `listAll(_:)` and `listAllInfo(_:)` are not
paged; on a large library prefer `listDirectory(_:)` or filtered queries with `window:`.

`events(for:)` and `messages(on:)` finish when their connection drops; the app decides when to start a new stream
(for example when it returns to the foreground on iOS).

## App requirements

On iOS, connecting to a server on the local network needs `NSLocalNetworkUsageDescription` in the app's Info.plist,
and `NSBonjourServices` containing `_mpd._tcp` when browsing for servers with `NWBrowser`. On macOS, sandboxed apps
need the `com.apple.security.network.client` entitlement.

## Development

```bash
swift test
```

Live tests run against a real server when `MPD_TEST_HOST` (and optionally `MPD_TEST_PORT`) are set:

```bash
MPD_TEST_HOST=127.0.0.1 MPD_TEST_PORT=6600 swift test --filter LiveServerTests
```

Further live tests run when their variables are set:

| Variable | Test | Server requirement |
| --- | --- | --- |
| `MPD_TEST_SONG_URI` | Queue, playlist and database commands | A song in the database; **clears the queue** |
| `MPD_TEST_IDLE_TIMEOUT` | Reconnection after the idle timeout | Its `connection_timeout`, in seconds (use a short one) |
| `MPD_TEST_SOCKET` | Unix socket connection and `config` | The socket path (at most 104 bytes) |
| `MPD_TEST_SERVICE`, `MPD_TEST_SERVICE_PASSWORD` | Bonjour connection and password | An `_mpd._tcp` service reachable on the network |
| `MPD_TEST_STICKER_URI` | Stickers | A song, and MPD built with SQLite and a `sticker_file` |
| `MPD_TEST_MOUNT_URI` | Mounting | A network storage URI, `simple` database with `cache_directory` |
| `MPD_TEST_FINGERPRINT_URI` | Fingerprints | A song, and MPD built with Chromaprint |

In the iOS Simulator, prefix each variable with `TEST_RUNNER_` and run
`xcodebuild test -scheme libmpdclient.Swift -destination 'platform=iOS Simulator,name=iPhone 17'`.

`make check` runs SwiftFormat in lint mode, strict SwiftLint, the version check and the documentation coverage check;
`make format` applies formatting.

## Versioning

Releases use calendar versions, `YEAR.RELEASE` (tagged `YEAR.RELEASE.PATCH`), exposed as `LibMPDClientVersion`.
`Scripts/release.sh` moves `## Unreleased` in the changelog to a dated heading, updates the constant, commits and
tags locally; it never pushes, and a release that fails partway is undone. `--patch` releases a bug fix and `--dry-run` shows the next version.

## License

libmpdclient.Swift is available under the [BSD 3-Clause license](LICENSE) (SPDX: `BSD-3-Clause`), the same license
as the C [libmpdclient](https://github.com/MusicPlayerDaemon/libmpdclient). You may use, modify and distribute it in
open source or closed source apps; keep the copyright notice and license text with the source, reproduce them in the
documentation of binary distributions, and don't use the authors' names to endorse your product without permission.
