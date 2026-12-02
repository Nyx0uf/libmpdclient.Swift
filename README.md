# libmpdclient.Swift

A native Swift client for the [Music Player Daemon](https://www.musicpd.org/) protocol, for iOS and macOS apps.
It is a rewrite in the spirit of [libmpdclient](https://github.com/MusicPlayerDaemon/libmpdclient), built on
Network.framework and Swift concurrency, with no C code and no dependencies.

- Swift 6 language mode, strict concurrency, `NonisolatedNonsendingByDefault`
- macOS 26 and iOS 26
- TCP, Unix sockets (macOS) and Bonjour endpoints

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

Partitions are per connection on the server. `MPDClient` remembers the one chosen with `Configuration.partition` or
`switchPartition(to:)` and selects it again after reconnecting; restart `events(for:)` after switching.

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

Any command not wrapped yet is available through `execute(_:)` and `executeList(_:)`:

```swift
let response = try await client.execute(MPDCommand("sticker", "get", "song", uri, "rating"))
```

## Design

| Layer | Type | Role |
| --- | --- | --- |
| Transport | `MPDTransport`, `NetworkTransport` | Byte stream over `NWConnection` |
| Protocol | `MPDCommand`, `MPDFilter`, `MPDResponseParser` | Quoting, filter expressions, incremental parsing of lines, `ACK`s and binary payloads |
| Connection | `MPDConnection` (actor) | One protocol session; serializes commands, command lists |
| Client | `MPDClient` (actor) | Connects on demand, authenticates, reconnects after failures, typed API, `idle` event stream on a separate connection |

Commands are never retried automatically: after a connection failure the call throws, and the next call reconnects.
`events(for:)` finishes when its connection drops; the app decides when to start a new stream (for example when it
returns to the foreground on iOS).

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

`make check` runs SwiftFormat in lint mode and strict SwiftLint; `make format` applies formatting.
