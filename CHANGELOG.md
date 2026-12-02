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
