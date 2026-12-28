# Changelog

## Unreleased

## 2026.2.2 (2026-12-28)

- `searchPlaylist(_:_:window:)` sends the `window` keyword; every search with a window was rejected by the server.
- Text with a combining mark right after a quote, a backslash, `: ` or a sticker's `=` is escaped and parsed correctly. A tag value starting with one closed the connection.
- `Configuration.connectionTimeout` and the timeout of `MPDConnection.connect(to:timeout:)` also cover the server's greeting; for `MPDClient` they cover the password and connection settings too. A server that accepted the connection but never answered blocked every command.
- Cancelling a command in the middle of its reply no longer fails the commands waiting behind it; they are sent on a new connection.
- `add([uris], at:)` keeps the order when the list contains directories.
- `killServer()` replaces a connection closed by the idle timeout first, instead of reporting success without sending `kill`.
- Tags the server does not know no longer make every connection fail when they are in `Configuration.tagTypes`, and no longer disable every tag when passed to `setTagTypes(_:)`.
- Protocol features the server does not know no longer make every connection fail when they are in `Configuration.protocolFeatures`, and a rejected `setProtocolFeatures(_:)` keeps the previous ones.
- Dropping an `MPDClient` or `MPDConnection` without closing it closes its network connection.
- `seek(to:)` with a negative time seeks to the start instead of backwards from the current position.
- A server whose `max_output_buffer_size` is smaller than `Configuration.binaryChunkSize` keeps its default chunk size instead of failing every connection.
- `setPriority(_:ids:)` and `setPriority(_:positions:)` accept any number of entries, including none.
- `queue()` starts over when the queue changes between two pages, instead of skipping or repeating songs or failing.
- `setConsume(.oneshot)` and `MPDSort.added` (MPD 0.24), and `deletePartition(_:)` and `moveOutputToCurrentPartition(_:)` (MPD 0.22) throw `MPDError.unsupportedByServer` on older servers.
- An empty output attribute or an oversized `binary` length from the server no longer crashes the app.
- Arguments may contain any separator except a line feed, and the error for a line feed no longer repeats the argument, which could be a password.
- `MPDFilter.and([])` matches every song, including those without tags.
- A command that joined a connection attempt abandoned by `disconnect()` fails instead of briefly using that connection.
- `comments(for:)` reads a comment named `binary` as text instead of failing.
- `MPDSong` values whose URIs differ only in how an accent is encoded are no longer equal, since they are different files.
- The documentation of `comments(for:)` says that only the last value of a repeated name is returned.

## 2026.2.1 (2026-12-28)

- Correct the minimum MPD versions for positions, so older servers get `MPDError.unsupportedByServer` instead of an `ACK`: 0.23.3 for `add` (absolute positions included) and `addToPlaylist`, 0.23.4 for `searchAddToPlaylist`, and 0.23.5 for `findAdd` and `searchAdd` relative to the current song.
- Check the server version for `sort` and `window` in `findAdd`, `searchAdd` and `searchAddToPlaylist` (MPD 0.22) and for a range in `playlistURIs(_:range:)` (MPD 0.24).

## 2026.2 (2026-12-18)

- MPD 0.25 support, following libmpdclient 2.25–2.28: the `DiscSubtitle` and `ReleaseType` tags (`MPDTag.discSubtitle`, `MPDTag.releaseType`) and the `RealUri` song property (`MPDSong.realURI`), which was previously stored as a tag.
- `MPDSong.rangeStart` and `MPDSong.rangeEnd` parse the `Range` property in seconds.

## 2026.1 (2026-12-02)

- Licensed under the BSD 3-Clause license (`BSD-3-Clause`), like libmpdclient.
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
- After MPD closes an idle connection (`connection_timeout`), the next command is sent again on a new connection instead of failing, also when the close shows up as a reset or as a failed write.
- TCP connections send keepalive probes, so a server lost after a network change fails pending commands and event streams within about a minute instead of hanging.
- `disconnect()` during a connection attempt abandons it: the attempt fails with `MPDError.connectionClosed` and no longer reopens the connection or starts a duplicate one.
- Filters using MPD 0.24 operators or `added-since` throw `MPDError.unsupportedByServer` on older servers; `MPDFilter.minimumVersion` reports the requirement. `MPDFilter.audioFormat(_:)` and `audioFormatMatching(_:)` replace `audioFormat(_:_:)`, which accepted comparisons MPD rejects.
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
