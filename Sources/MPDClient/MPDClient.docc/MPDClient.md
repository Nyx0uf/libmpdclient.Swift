# ``MPDClient``

Control a Music Player Daemon from iOS and macOS apps with Swift concurrency.

## Overview

`MPDClient` implements the [MPD protocol](https://mpd.readthedocs.io/en/latest/protocol.html) natively in Swift,
on top of Network.framework. Create an ``MPDClient/MPDClient`` for a server, call its typed methods, and watch for
changes with ``MPDClient/MPDClient/events(for:)``:

```swift
let client = MPDClient(host: "music.local")
try await client.play()

for try await changed in client.events(for: [.player, .mixer]) {
	let status = try await client.status()
	print(status.state, status.volume ?? 0)
}
```

The client connects on first use, authenticates, and reconnects after failures. Settings the server keeps per
connection (partition, tag types, protocol features) are applied again to every new connection.

## Topics

### Essentials

- ``MPDClient/MPDClient``
- ``MPDClient/MPDClient/Configuration``
- ``MPDEndpoint``
- ``MPDError``

### Status and playback

- ``MPDStatus``
- ``MPDStats``
- ``MPDPlaybackState``
- ``MPDOneShotMode``
- ``MPDReplayGainMode``
- ``MPDAudioFormat``

### Songs, queue and library

- ``MPDSong``
- ``MPDTag``
- ``MPDQueuePosition``
- ``MPDQueueChange``
- ``MPDFilter``
- ``MPDSort``
- ``MPDDirectoryEntry``
- ``MPDFileEntry``
- ``MPDTagGroup``
- ``MPDCountGroup``

### Stored playlists

- ``MPDStoredPlaylist``
- ``MPDSaveMode``

### Outputs, partitions and mounts

- ``MPDOutput``
- ``MPDMount``
- ``MPDNeighbor``

### Stickers

- ``MPDStickerType``
- ``MPDStickerComparison``
- ``MPDStickerSort``
- ``MPDStickerMatch``

### Events and messages

- ``MPDSubsystem``
- ``MPDMessage``

### Server capabilities

- ``MPDVersion``
- ``MPDProtocolFeature``
- ``MPDDecoderPlugin``

### Low-level protocol access

- ``MPDConnection``
- ``MPDCommand``
- ``MPDResponse``
- ``MPDPair``
- ``MPDAck``
- ``MPDTransport``
- ``NetworkTransport``

### Versioning

- ``LibMPDClientVersion``
