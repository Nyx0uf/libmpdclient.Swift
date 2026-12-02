# Changelog

## Unreleased

- Network transport over `NWConnection` for TCP, Unix socket and Bonjour endpoints.
- Incremental protocol parser with command lists, `ACK` errors and binary payloads.
- `MPDConnection` actor that serializes commands on one session.
- `MPDClient` actor with on-demand connection, password and `binarylimit` setup, and an `idle` event stream.
- Typed commands for status, playback, options, queue, database search and listing, stored playlists, outputs and cover art.
