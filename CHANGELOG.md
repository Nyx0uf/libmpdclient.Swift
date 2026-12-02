# Changelog

## Unreleased

- Network transport over `NWConnection` for TCP, Unix socket and Bonjour endpoints.
- Incremental protocol parser with command lists, `ACK` errors and binary payloads.
- `MPDConnection` actor that serializes commands on one session.
- `MPDClient` actor with on-demand connection, password and `binarylimit` setup, and an `idle` event stream.
- Typed commands for status, playback, options, queue, database search and listing, stored playlists, outputs and cover art.
- Stickers on songs, playlists and tag values: get, list, set, increment, delete, find with comparisons, sort and window, plus sticker names and types.
- Partitions: list, create, delete, switch and move outputs. `MPDClient.Configuration.partition` and `switchPartition(to:)` keep the partition across reconnections and apply it to new event streams.
- Mounts: list, mount, unmount, and storages found by neighbor plugins.
- Client-to-client messages: `messages(on:)` streams messages on a dedicated subscribed connection; `sendMessage(_:to:)` and `channels()`.
- Chromaprint fingerprints with `fingerprint(for:)`.
- After MPD closes an idle connection (`connection_timeout`), the next command is sent again on a new connection instead of failing.
- Long `add([uris])` lists are split below the command list size limit, and `queue()` is fetched in pages.
- Methods that need a newer MPD throw `MPDError.unsupportedByServer` without sending anything; `supports(_:)` checks a version.
- Tag types and protocol features: `tagTypes()`, `availableTagTypes()`, `setTagTypes(_:)`, `protocolFeatures()`, `availableProtocolFeatures()`, `setProtocolFeatures(_:)`, and matching `Configuration` settings, applied again after every reconnection.
- Reflection and connection commands: `ping()`, `killServer()`, `commands()`, `unavailableCommands()`, `urlHandlers()`, `decoders()`, `serverConfiguration()`.
- Playback: `seek(id:to:)`, `setMixRampThreshold(_:)`, `setMixRampDelay(_:)`.
- Queue: `MPDQueuePosition` with positions relative to the current song for `add`, `addSong` and batch adds; `queueFind`, `queueSearch`, `queuePositionChanges(since:in:)`, `swap(position:with:)`, `setPriority(_:positions:)`, `setPlaybackRange(id:start:end:)`, `addTag(_:value:toID:)`, `clearTags(id:tag:)`.
- Database: `listFiles(_:)`, `listAll(_:)`, `listAllInfo(_:)`, `comments(for:)`, `list(_:filter:groupedBy:)`, `count(_:groupedBy:)`, `searchAddToPlaylist`, and window and position options for `findAdd` and `searchAdd`.
- Stored playlists: `playlistURIs(_:range:)`, `playlistLength(_:)`, `searchPlaylist(_:_:window:)`, loading a range at a position, `saveQueue(as:mode:)` with append and replace, adding at a position, and removing or moving ranges.
- Outputs: `setOutputAttribute(_:_:to:)`. Stickers: `stickerNamesAndTypes(type:)`.
- Command extensions are split into one file per protocol area; DocC catalog; calendar versioning with `LibMPDClientVersion`, `Scripts/release.sh` and `Scripts/check-version.sh`.
