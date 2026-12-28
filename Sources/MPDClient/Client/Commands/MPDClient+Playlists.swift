import Foundation

// MARK: - Stored playlists

/// Stored playlist commands.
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

	/// Returns only the song URIs of a stored playlist, optionally for a range of positions (MPD 0.24 or later).
	public func playlistURIs(_ name: String, range: Range<Int>? = nil) async throws -> [String] {
		if range != nil {
			try await require(MPDVersion(0, 24), for: "listplaylist with a range")
		}
		let arguments = [name] + (range.map { [MPDRangeArgument.format($0)] } ?? [])
		return try await execute(MPDCommand("listplaylist", arguments: arguments)).values(for: "file")
	}

	/// Returns the number of songs and total duration in seconds of a stored playlist (MPD 0.24 or later).
	public func playlistLength(_ name: String) async throws -> (songs: Int, duration: TimeInterval) {
		try await require(MPDVersion(0, 24), for: "playlistlength")
		let fields = try await MPDFields(execute(MPDCommand("playlistlength", name)).pairs)
		return (fields.int("songs") ?? 0, fields.double("playtime") ?? 0)
	}

	/// Returns the songs of a stored playlist that match a filter, ignoring case (MPD 0.24 or later).
	public func searchPlaylist(_ name: String, _ filter: MPDFilter, window: Range<Int>? = nil) async throws -> [MPDSong] {
		try await require(MPDVersion(0, 24), for: "searchplaylist")
		let arguments = [name, filter.expression] + (window.map { ["window", MPDRangeArgument.format($0)] } ?? [])
		return try await MPDSong.list(from: execute(MPDCommand("searchplaylist", arguments: arguments)))
	}

	/// Adds a stored playlist, or a range of its songs, to the queue.
	///
	/// - Parameters:
	///   - name: The stored playlist name.
	///   - range: The playlist positions to add, or `nil` for every song.
	///   - position: Where to insert the songs (MPD 0.23.1 or later), or `nil` for the end.
	public func loadPlaylist(_ name: String, range: Range<Int>? = nil, at position: MPDQueuePosition? = nil) async throws {
		var arguments = [name]
		if let position {
			try await require(MPDVersion(0, 23, 1), for: "load with a position")
			// The position argument must follow a range; `0:` selects the whole playlist.
			arguments += [range.map(MPDRangeArgument.format) ?? MPDRangeArgument.format(0...), position.argument]
		} else if let range {
			arguments.append(MPDRangeArgument.format(range))
		}
		try await execute(MPDCommand("load", arguments: arguments))
	}

	/// Saves the queue as a stored playlist.
	///
	/// - Parameters:
	///   - name: The stored playlist name.
	///   - mode: Whether to create, append to or replace the playlist; modes other
	///     than `create` need MPD 0.24 or later.
	public func saveQueue(as name: String, mode: MPDSaveMode = .create) async throws {
		if mode == .create {
			try await run("save", name)
		} else {
			try await require(MPDVersion(0, 24), for: "save \(mode.rawValue)")
			try await run("save", name, mode.rawValue)
		}
	}

	/// Renames a stored playlist.
	public func renamePlaylist(_ name: String, to newName: String) async throws {
		try await run("rename", name, newName)
	}

	/// Deletes a stored playlist.
	public func deletePlaylist(_ name: String) async throws {
		try await run("rm", name)
	}

	/// Adds a song or directory to a stored playlist, creating the playlist if needed.
	///
	/// - Parameters:
	///   - name: The stored playlist name.
	///   - uri: The song or directory to add.
	///   - position: Where to insert it (MPD 0.23.3 or later), or `nil` for the end.
	public func addToPlaylist(_ name: String, uri: String, at position: Int? = nil) async throws {
		if let position {
			try await require(MPDVersion(0, 23, 3), for: "playlistadd with a position")
			try await run("playlistadd", name, uri, String(position))
		} else {
			try await run("playlistadd", name, uri)
		}
	}

	/// Removes the song at a position from a stored playlist.
	public func removeFromPlaylist(_ name: String, position: Int) async throws {
		try await run("playlistdelete", name, String(position))
	}

	/// Removes the songs in a range of positions from a stored playlist (MPD 0.23.3 or later).
	public func removeFromPlaylist(_ name: String, positions: Range<Int>) async throws {
		try await require(MPDVersion(0, 23, 3), for: "playlistdelete with a range")
		try await run("playlistdelete", name, MPDRangeArgument.format(positions))
	}

	/// Moves a song within a stored playlist.
	public func moveInPlaylist(_ name: String, from position: Int, to destination: Int) async throws {
		try await run("playlistmove", name, String(position), String(destination))
	}

	/// Moves a range of songs within a stored playlist (MPD 0.24 or later).
	public func moveInPlaylist(_ name: String, positions: Range<Int>, to destination: Int) async throws {
		try await require(MPDVersion(0, 24), for: "playlistmove with a range")
		try await run("playlistmove", name, MPDRangeArgument.format(positions), String(destination))
	}

	/// Removes every song from a stored playlist.
	public func clearPlaylist(_ name: String) async throws {
		try await run("playlistclear", name)
	}
}
