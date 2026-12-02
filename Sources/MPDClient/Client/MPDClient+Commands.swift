import Foundation

// MARK: - Status

extension MPDClient {
	/// Returns the player and queue state.
	public func status() async throws -> MPDStatus {
		try await MPDStatus(response: execute(MPDCommand("status")))
	}

	/// Returns the current song, or `nil` when the queue has no current song.
	public func currentSong() async throws -> MPDSong? {
		try await MPDSong.list(from: execute(MPDCommand("currentsong"))).first
	}

	/// Returns database and playback statistics.
	public func stats() async throws -> MPDStats {
		try await MPDStats(response: execute(MPDCommand("stats")))
	}

	/// Clears the error reported in `MPDStatus.error`.
	public func clearError() async throws {
		try await run("clearerror")
	}

	/// Sends a command whose response carries no data.
	func run(_ name: String, _ arguments: String...) async throws {
		_ = try await execute(MPDCommand(name, arguments: arguments))
	}
}

// MARK: - Playback

extension MPDClient {
	/// Starts playback at the current song, or resumes when paused.
	public func play() async throws {
		try await run("play")
	}

	/// Starts playback at a queue position.
	public func play(position: Int) async throws {
		try await run("play", String(position))
	}

	/// Starts playback at a queue entry identifier.
	public func play(id: Int) async throws {
		try await run("playid", String(id))
	}

	/// Pauses or resumes playback.
	public func setPaused(_ paused: Bool) async throws {
		try await run("pause", paused ? "1" : "0")
	}

	/// Toggles between playing and paused.
	public func togglePause() async throws {
		try await run("pause")
	}

	/// Stops playback.
	public func stop() async throws {
		try await run("stop")
	}

	/// Plays the next song in the queue.
	public func next() async throws {
		try await run("next")
	}

	/// Plays the previous song in the queue.
	public func previous() async throws {
		try await run("previous")
	}

	/// Seeks within the current song to an absolute time in seconds.
	public func seek(to seconds: TimeInterval) async throws {
		try await run("seekcur", Self.format(seconds))
	}

	/// Seeks within the current song by a relative offset in seconds.
	public func seek(by seconds: TimeInterval) async throws {
		try await run("seekcur", (seconds < 0 ? "" : "+") + Self.format(seconds))
	}

	/// Seeks to a time in seconds within the song at a queue position.
	public func seek(position: Int, to seconds: TimeInterval) async throws {
		try await run("seek", String(position), Self.format(seconds))
	}

	/// Sets the volume from 0 to 100.
	public func setVolume(_ volume: Int) async throws {
		try await run("setvol", String(min(max(volume, 0), 100)))
	}

	/// Changes the volume by a relative amount.
	public func changeVolume(by delta: Int) async throws {
		try await run("volume", (delta < 0 ? "" : "+") + String(delta))
	}

	/// Returns the volume from 0 to 100, or `nil` when the server has no mixer (MPD 0.23 or later).
	public func volume() async throws -> Int? {
		try await execute(MPDCommand("getvol")).value(for: "volume").flatMap { Int($0) }
	}

	/// Turns queue repeat on or off.
	public func setRepeat(_ isOn: Bool) async throws {
		try await run("repeat", isOn ? "1" : "0")
	}

	/// Turns random order on or off.
	public func setRandom(_ isOn: Bool) async throws {
		try await run("random", isOn ? "1" : "0")
	}

	/// Sets the single mode.
	public func setSingle(_ mode: MPDOneShotMode) async throws {
		try await run("single", mode.rawValue)
	}

	/// Sets the consume mode; `oneshot` requires MPD 0.24 or later.
	public func setConsume(_ mode: MPDOneShotMode) async throws {
		try await run("consume", mode.rawValue)
	}

	/// Sets the crossfade duration in whole seconds.
	public func setCrossfade(_ seconds: Int) async throws {
		try await run("crossfade", String(max(seconds, 0)))
	}

	/// Returns the replay gain mode.
	public func replayGainMode() async throws -> MPDReplayGainMode {
		let value = try await execute(MPDCommand("replay_gain_status")).value(for: "replay_gain_mode")
		guard let value, let mode = MPDReplayGainMode(rawValue: value) else {
			throw MPDError.malformedResponse("replay_gain_status has no valid mode")
		}

		return mode
	}

	/// Sets the replay gain mode.
	public func setReplayGainMode(_ mode: MPDReplayGainMode) async throws {
		try await run("replay_gain_mode", mode.rawValue)
	}

	/// Formats seconds with millisecond precision and without a trailing exponent.
	static func format(_ seconds: TimeInterval) -> String {
		seconds.formatted(.number.precision(.fractionLength(0...3)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
	}
}

// MARK: - Queue

extension MPDClient {
	/// Returns every entry in the queue.
	public func queue() async throws -> [MPDSong] {
		try await MPDSong.list(from: execute(MPDCommand("playlistinfo")))
	}

	/// Returns the queue entries in a range of positions.
	public func queue(_ positions: Range<Int>) async throws -> [MPDSong] {
		try await MPDSong.list(from: execute(MPDCommand("playlistinfo", MPDRangeArgument.format(positions))))
	}

	/// Returns the entry with a queue identifier.
	public func queueEntry(id: Int) async throws -> MPDSong? {
		try await MPDSong.list(from: execute(MPDCommand("playlistid", String(id)))).first
	}

	/// Returns the entries changed since a queue version from `MPDStatus.queueVersion`.
	///
	/// Combine with the new `queueLength` to drop entries past the end of the queue.
	public func queueChanges(since version: Int) async throws -> [MPDSong] {
		try await MPDSong.list(from: execute(MPDCommand("plchanges", String(version))))
	}

	/// Adds a song or directory to the end of the queue, or at a position.
	///
	/// Directories are added recursively. Use `addSong(_:at:)` to get the new entry's identifier.
	public func add(_ uri: String, at position: Int? = nil) async throws {
		try await execute(MPDCommand("add", arguments: [uri] + (position.map { [String($0)] } ?? [])))
	}

	/// Adds one song and returns its queue identifier.
	@discardableResult
	public func addSong(_ uri: String, at position: Int? = nil) async throws -> Int {
		let response = try await execute(MPDCommand("addid", arguments: [uri] + (position.map { [String($0)] } ?? [])))
		guard let id = response.value(for: "Id").flatMap({ Int($0) }) else {
			throw MPDError.malformedResponse("addid returned no Id")
		}

		return id
	}

	/// Adds several songs or directories in one command list.
	public func add(_ uris: [String]) async throws {
		_ = try await executeList(uris.map { MPDCommand("add", $0) })
	}

	/// Removes the entry at a queue position.
	public func delete(position: Int) async throws {
		try await run("delete", String(position))
	}

	/// Removes the entries in a range of queue positions.
	public func delete(positions: Range<Int>) async throws {
		try await run("delete", MPDRangeArgument.format(positions))
	}

	/// Removes the entry with a queue identifier.
	public func delete(id: Int) async throws {
		try await run("deleteid", String(id))
	}

	/// Moves the entries in a range of positions so the first lands at `destination`.
	public func move(positions: Range<Int>, to destination: Int) async throws {
		try await run("move", MPDRangeArgument.format(positions), String(destination))
	}

	/// Moves the entry with a queue identifier to a position.
	public func move(id: Int, to destination: Int) async throws {
		try await run("moveid", String(id), String(destination))
	}

	/// Swaps the entries with two queue identifiers.
	public func swap(id first: Int, with second: Int) async throws {
		try await run("swapid", String(first), String(second))
	}

	/// Shuffles the queue, or only a range of positions.
	public func shuffle(_ positions: Range<Int>? = nil) async throws {
		try await execute(MPDCommand("shuffle", arguments: positions.map { [MPDRangeArgument.format($0)] } ?? []))
	}

	/// Sets the priority, from 0 to 255, of queue entries; higher plays first in random mode.
	public func setPriority(_ priority: Int, ids: [Int]) async throws {
		try await execute(MPDCommand("prioid", arguments: [String(min(max(priority, 0), 255))] + ids.map(String.init)))
	}

	/// Removes every entry from the queue.
	public func clearQueue() async throws {
		try await run("clear")
	}
}

// MARK: - Database

extension MPDClient {
	/// Lists the songs, directories and playlists in a directory, `""` being the root.
	public func listDirectory(_ path: String = "") async throws -> [MPDDirectoryEntry] {
		try await MPDDirectoryEntry.list(from: execute(MPDCommand("lsinfo", path)))
	}

	/// Returns the songs that match a filter exactly (case-sensitive by default).
	///
	/// - Parameters:
	///   - filter: The filter expression.
	///   - sort: The result order, or `nil` for database order.
	///   - window: A range of result indices to return, for paging.
	public func find(_ filter: MPDFilter, sort: MPDSort? = nil, window: Range<Int>? = nil) async throws -> [MPDSong] {
		try await MPDSong.list(from: execute(Self.query("find", filter, sort, window)))
	}

	/// Returns the songs that match a filter, ignoring case.
	public func search(_ filter: MPDFilter, sort: MPDSort? = nil, window: Range<Int>? = nil) async throws -> [MPDSong] {
		try await MPDSong.list(from: execute(Self.query("search", filter, sort, window)))
	}

	/// Adds the songs that match a filter exactly to the queue.
	public func findAdd(_ filter: MPDFilter, sort: MPDSort? = nil) async throws {
		try await execute(Self.query("findadd", filter, sort, nil))
	}

	/// Adds the songs that match a filter, ignoring case, to the queue.
	public func searchAdd(_ filter: MPDFilter, sort: MPDSort? = nil) async throws {
		try await execute(Self.query("searchadd", filter, sort, nil))
	}

	/// Returns the distinct values of a tag, optionally restricted by a filter.
	public func list(_ tag: MPDTag, filter: MPDFilter? = nil) async throws -> [String] {
		let arguments = [tag.rawValue] + (filter.map { [$0.expression] } ?? [])
		return try await execute(MPDCommand("list", arguments: arguments)).values(for: tag.rawValue)
	}

	/// Returns the number of songs and their total duration in seconds for a filter.
	public func count(_ filter: MPDFilter) async throws -> (songs: Int, duration: TimeInterval) {
		let fields = try await MPDFields(execute(MPDCommand("count", filter.expression)).pairs)
		return (fields.int("songs") ?? 0, fields.double("playtime") ?? 0)
	}

	/// Starts a database update, of one path or everything, and returns its job identifier.
	@discardableResult
	public func updateDatabase(_ path: String? = nil, rescan: Bool = false) async throws -> Int {
		let response = try await execute(MPDCommand(rescan ? "rescan" : "update", arguments: path.map { [$0] } ?? []))
		guard let job = response.value(for: "updating_db").flatMap({ Int($0) }) else {
			throw MPDError.malformedResponse("update returned no job identifier")
		}

		return job
	}

	/// Builds a `find`-style command with optional sort and window arguments.
	private static func query(_ name: String, _ filter: MPDFilter, _ sort: MPDSort?, _ window: Range<Int>?) -> MPDCommand {
		var arguments = [filter.expression]
		if let sort {
			arguments += ["sort", sort.argument]
		}
		if let window {
			arguments += ["window", MPDRangeArgument.format(window)]
		}
		return MPDCommand(name, arguments: arguments)
	}
}

// MARK: - Stored playlists

extension MPDClient {
	/// Returns the stored playlists.
	public func playlists() async throws -> [MPDStoredPlaylist] {
		let response = try await execute(MPDCommand("listplaylists"))
		return response.groups(startingWith: ["playlist"]).map { pairs in
			MPDStoredPlaylist(name: pairs[0].value, lastModified: MPDFields(pairs).date("Last-Modified"))
		}
	}

	/// Returns the songs in a stored playlist.
	public func playlistSongs(_ name: String) async throws -> [MPDSong] {
		try await MPDSong.list(from: execute(MPDCommand("listplaylistinfo", name)))
	}

	/// Appends a stored playlist to the queue.
	public func loadPlaylist(_ name: String) async throws {
		try await run("load", name)
	}

	/// Saves the queue as a new stored playlist.
	public func saveQueue(as name: String) async throws {
		try await run("save", name)
	}

	/// Renames a stored playlist.
	public func renamePlaylist(_ name: String, to newName: String) async throws {
		try await run("rename", name, newName)
	}

	/// Deletes a stored playlist.
	public func deletePlaylist(_ name: String) async throws {
		try await run("rm", name)
	}

	/// Appends a song to a stored playlist, creating the playlist if needed.
	public func addToPlaylist(_ name: String, uri: String) async throws {
		try await run("playlistadd", name, uri)
	}

	/// Removes the song at a position from a stored playlist.
	public func removeFromPlaylist(_ name: String, position: Int) async throws {
		try await run("playlistdelete", name, String(position))
	}

	/// Moves a song within a stored playlist.
	public func moveInPlaylist(_ name: String, from position: Int, to destination: Int) async throws {
		try await run("playlistmove", name, String(position), String(destination))
	}

	/// Removes every song from a stored playlist.
	public func clearPlaylist(_ name: String) async throws {
		try await run("playlistclear", name)
	}
}

// MARK: - Outputs

extension MPDClient {
	/// Returns the audio outputs.
	public func outputs() async throws -> [MPDOutput] {
		try await execute(MPDCommand("outputs")).groups(startingWith: ["outputid"]).compactMap(MPDOutput.init)
	}

	/// Enables or disables an audio output.
	public func setOutput(_ id: Int, enabled: Bool) async throws {
		try await run(enabled ? "enableoutput" : "disableoutput", String(id))
	}

	/// Toggles an audio output.
	public func toggleOutput(_ id: Int) async throws {
		try await run("toggleoutput", String(id))
	}
}

// MARK: - Cover art

extension MPDClient {
	/// Returns the cover file (such as `cover.jpg`) in the song's directory, or `nil` if there is none.
	public func albumArt(for uri: String) async throws -> Data? {
		try await readBinary("albumart", uri: uri)
	}

	/// Returns the picture embedded in the song file, or `nil` if there is none (MPD 0.22 or later).
	public func embeddedPicture(for uri: String) async throws -> Data? {
		try await readBinary("readpicture", uri: uri)
	}

	/// Fetches a binary resource chunk by chunk until its announced size is reached.
	private func readBinary(_ command: String, uri: String) async throws -> Data? {
		var data = Data()
		var size: Int?
		repeat {
			let response: MPDResponse
			do {
				response = try await execute(MPDCommand(command, uri, String(data.count)))
			} catch let MPDError.server(ack) where ack.code == .noExist {
				return nil
			}
			guard let chunk = response.binary, let total = response.value(for: "size").flatMap({ Int($0) }) else {
				// `readpicture` answers with an empty response when the file has no picture.
				return nil
			}
			guard !chunk.isEmpty || data.count >= total else {
				throw MPDError.malformedResponse("\(command) returned an empty chunk before the end")
			}

			size = total
			data.append(chunk)
		} while data.count < size ?? 0
		return data
	}
}

// MARK: - Stickers

extension MPDClient {
	/// Returns the value of one sticker, or `nil` when it is not set.
	///
	/// Stickers need a `sticker_file` in the server configuration.
	public func sticker(_ name: String, type: MPDStickerType = .song, uri: String) async throws -> String? {
		do {
			return try await MPDStickerParser.stickers(from: execute(MPDCommand("sticker", "get", type.rawValue, uri, name)))[name]
		} catch let MPDError.server(ack) where ack.code == .noExist {
			return nil
		}
	}

	/// Returns every sticker on an object, by name.
	public func stickers(type: MPDStickerType = .song, uri: String) async throws -> [String: String] {
		do {
			return try await MPDStickerParser.stickers(from: execute(MPDCommand("sticker", "list", type.rawValue, uri)))
		} catch let MPDError.server(ack) where ack.code == .noExist {
			return [:]
		}
	}

	/// Sets a sticker, replacing any previous value.
	public func setSticker(_ name: String, to value: String, type: MPDStickerType = .song, uri: String) async throws {
		try await run("sticker", "set", type.rawValue, uri, name, value)
	}

	/// Adds to an integer sticker, starting from 0 when it is not set (MPD 0.24 or later).
	public func incrementSticker(_ name: String, by amount: Int = 1, type: MPDStickerType = .song, uri: String) async throws {
		try await run("sticker", amount < 0 ? "dec" : "inc", type.rawValue, uri, name, String(amount.magnitude))
	}

	/// Removes one sticker, or every sticker on the object when `name` is `nil`.
	public func deleteSticker(_ name: String? = nil, type: MPDStickerType = .song, uri: String) async throws {
		try await execute(MPDCommand("sticker", arguments: ["delete", type.rawValue, uri] + (name.map { [$0] } ?? [])))
	}

	/// Finds the objects that carry a sticker, optionally comparing its value.
	///
	/// - Parameters:
	///   - name: The sticker name.
	///   - type: The object type.
	///   - uri: For songs, the directory to search, `""` being the whole database; for other types, `""`.
	///   - comparison: An operator and value the sticker must match, or `nil` for any value.
	///   - sort: The result order (MPD 0.24 or later).
	///   - window: A range of result indices to return (MPD 0.24 or later).
	public func findStickers(
		_ name: String,
		type: MPDStickerType = .song,
		under uri: String = "",
		matching comparison: (MPDStickerComparison, String)? = nil,
		sort: MPDStickerSort? = nil,
		window: Range<Int>? = nil
	) async throws -> [MPDStickerMatch] {
		var arguments = ["find", type.rawValue, uri, name]
		if let (comparison, value) = comparison {
			arguments += [comparison.rawValue, value]
		}
		if let sort {
			arguments += ["sort", sort.argument]
		}
		if let window {
			arguments += ["window", MPDRangeArgument.format(window)]
		}
		return try await MPDStickerParser.matches(from: execute(MPDCommand("sticker", arguments: arguments)))
	}

	/// Returns the distinct sticker names in the database (MPD 0.24 or later).
	public func stickerNames() async throws -> [String] {
		try await execute(MPDCommand("stickernames")).values(for: "name")
	}

	/// Returns the object types that accept stickers (MPD 0.24 or later).
	public func stickerTypes() async throws -> [MPDStickerType] {
		try await execute(MPDCommand("stickertypes")).values(for: "stickertype").map(MPDStickerType.init)
	}
}

// MARK: - Partitions

extension MPDClient {
	/// Returns the names of the partitions on the server.
	public func partitions() async throws -> [String] {
		try await execute(MPDCommand("listpartitions")).values(for: "partition")
	}

	/// Moves this client to a partition, which has its own queue, player and outputs.
	///
	/// The choice is kept for later reconnections. Event streams started before the
	/// switch stay on the previous partition; start a new `events(for:)` stream.
	public func switchPartition(to name: String) async throws {
		try await run("partition", name)
		partition = name
	}

	/// Creates a partition.
	public func createPartition(_ name: String) async throws {
		try await run("newpartition", name)
	}

	/// Deletes a partition; it must not be the current partition of any client and must have no outputs.
	public func deletePartition(_ name: String) async throws {
		try await run("delpartition", name)
	}

	/// Moves an output, by name, into the current partition.
	public func moveOutputToCurrentPartition(_ outputName: String) async throws {
		try await run("moveoutput", outputName)
	}
}

// MARK: - Mounts

extension MPDClient {
	/// Returns the storages mounted into the music directory, including the root.
	public func mounts() async throws -> [MPDMount] {
		try await MPDMount.list(from: execute(MPDCommand("listmounts")))
	}

	/// Mounts a storage URI at a path in the music directory.
	///
	/// The URI must be one of the server's storage plugins, such as `nfs://` or `smb://`; plain local paths are
	/// rejected. Mounting needs the `simple` database plugin with a `cache_directory`.
	public func mount(_ uri: String, at path: String) async throws {
		try await run("mount", path, uri)
	}

	/// Unmounts the storage at a path.
	public func unmount(_ path: String) async throws {
		try await run("unmount", path)
	}

	/// Returns the storages found on the local network by the server's neighbor plugins.
	public func neighbors() async throws -> [MPDNeighbor] {
		try await MPDNeighbor.list(from: execute(MPDCommand("listneighbors")))
	}
}

// MARK: - Client-to-client messages

extension MPDClient {
	/// Returns the channels that at least one client is subscribed to.
	public func channels() async throws -> [String] {
		try await execute(MPDCommand("channels")).values(for: "channel")
	}

	/// Sends a message to every client subscribed to a channel.
	///
	/// The server rejects the message when no client is subscribed to the channel.
	/// To receive messages, use `messages(on:)`.
	public func sendMessage(_ text: String, to channel: String) async throws {
		try await run("sendmessage", channel, text)
	}
}

// MARK: - Fingerprints

extension MPDClient {
	/// Returns the Chromaprint fingerprint of a song, for lookups such as AcoustID (MPD 0.22 or later).
	///
	/// The server must be built with Chromaprint; decoding the song can take a few seconds.
	public func fingerprint(for uri: String) async throws -> String {
		guard let fingerprint = try await execute(MPDCommand("getfingerprint", uri)).value(for: "chromaprint") else {
			throw MPDError.malformedResponse("getfingerprint returned no chromaprint")
		}

		return fingerprint
	}
}
