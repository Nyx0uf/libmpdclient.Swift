import Foundation

// MARK: - Queue

/// Queue commands.
extension MPDClient {
	/// Returns every entry in the queue, fetched in pages to stay below the server's output buffer limit.
	public func queue() async throws -> [MPDSong] {
		let pageSize = 2000
		var songs: [MPDSong] = []
		while true {
			let page = try await queue(songs.count..<songs.count + pageSize)
			songs += page
			if page.count < pageSize {
				return songs
			}
		}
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
	public func queueChanges(since version: Int, in positions: Range<Int>? = nil) async throws -> [MPDSong] {
		let range = positions.map { [MPDRangeArgument.format($0)] } ?? []
		return try await MPDSong.list(from: execute(MPDCommand("plchanges", arguments: [String(version)] + range)))
	}

	/// Returns only the positions and identifiers of the entries changed since a queue version.
	///
	/// Cheaper than `queueChanges(since:in:)` when the app already has the songs' metadata.
	public func queuePositionChanges(since version: Int, in positions: Range<Int>? = nil) async throws -> [MPDQueueChange] {
		let range = positions.map { [MPDRangeArgument.format($0)] } ?? []
		return try await MPDQueueChange.list(from: execute(MPDCommand("plchangesposid", arguments: [String(version)] + range)))
	}

	/// Returns the queue entries that match a filter exactly.
	///
	/// - Parameters:
	///   - filter: The filter expression.
	///   - sort: The result order (MPD 0.24 or later).
	///   - window: A range of result indices to return (MPD 0.24 or later).
	public func queueFind(_ filter: MPDFilter, sort: MPDSort? = nil, window: Range<Int>? = nil) async throws -> [MPDSong] {
		try await queueQuery("playlistfind", filter, sort, window)
	}

	/// Returns the queue entries that match a filter, ignoring case.
	///
	/// - Parameters:
	///   - filter: The filter expression.
	///   - sort: The result order (MPD 0.24 or later).
	///   - window: A range of result indices to return (MPD 0.24 or later).
	public func queueSearch(_ filter: MPDFilter, sort: MPDSort? = nil, window: Range<Int>? = nil) async throws -> [MPDSong] {
		try await queueQuery("playlistsearch", filter, sort, window)
	}

	/// Adds a song or directory to the end of the queue, or at a position.
	///
	/// Directories are added recursively. Use `addSong(_:at:)` to get the new entry's identifier.
	/// Any position needs MPD 0.23.3 or later; `addSong(_:at:)` accepts one on older servers.
	public func add(_ uri: String, at position: MPDQueuePosition? = nil) async throws {
		if position != nil {
			try await require(MPDVersion(0, 23, 3), for: "add with a position")
		}
		try await execute(MPDCommand("add", arguments: [uri] + (position.map { [$0.argument] } ?? [])))
	}

	/// Adds one song and returns its queue identifier.
	///
	/// Positions relative to the current song need MPD 0.23 or later.
	@discardableResult
	public func addSong(_ uri: String, at position: MPDQueuePosition? = nil) async throws -> Int {
		if position?.isRelative == true {
			try await require(MPDVersion(0, 23), for: "addid with a relative position")
		}
		let response = try await execute(MPDCommand("addid", arguments: [uri] + (position.map { [$0.argument] } ?? [])))
		guard let id = response.value(for: "Id").flatMap({ Int($0) }) else {
			throw MPDError.malformedResponse("addid returned no Id")
		}

		return id
	}

	/// Adds several songs or directories in order, at the end of the queue or from a position.
	///
	/// Large lists are sent in several command lists to stay below the server's command list size limit;
	/// if one fails, the songs of earlier lists stay in the queue. Any position needs MPD 0.23.3 or later.
	/// At an absolute position or after the current song, the last item is sent first.
	public func add(_ uris: [String], at position: MPDQueuePosition? = nil) async throws {
		if position != nil {
			try await require(MPDVersion(0, 23, 3), for: "add with a position")
		}
		// A directory adds an unknown number of songs, so instead of advancing the position,
		// insert every item at the same one, starting with the last where that pushes earlier insertions back.
		let isReversed = position?.pushesBackInsertions == true
		try await executeBatched((isReversed ? uris.reversed() : uris).map { uri in
			MPDCommand("add", arguments: [uri] + (position.map { [$0.argument] } ?? []))
		})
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

	/// Swaps the entries at two queue positions.
	public func swap(position first: Int, with second: Int) async throws {
		try await run("swap", String(first), String(second))
	}

	/// Sets the priority, from 0 to 255, of the entries in ranges of queue positions.
	public func setPriority(_ priority: Int, positions: [Range<Int>]) async throws {
		let ranges = positions.map(MPDRangeArgument.format)
		try await execute(MPDCommand("prio", arguments: [String(min(max(priority, 0), 255))] + ranges))
	}

	/// Plays only part of a queue entry, from `start` to `end` seconds; `nil` bounds mean the song's start or end.
	///
	/// Passing `nil` for both restores the whole song. The entry must not be the current song.
	public func setPlaybackRange(id: Int, start: TimeInterval?, end: TimeInterval?) async throws {
		try await run("rangeid", String(id), (start.map(Self.format) ?? "") + ":" + (end.map(Self.format) ?? ""))
	}

	/// Adds a tag value to a queue entry; only remote streams accept tags.
	public func addTag(_ tag: MPDTag, value: String, toID id: Int) async throws {
		try await run("addtagid", String(id), tag.rawValue, value)
	}

	/// Removes the tags added to a queue entry, or only the values of one tag.
	public func clearTags(id: Int, tag: MPDTag? = nil) async throws {
		try await execute(MPDCommand("cleartagid", arguments: [String(id)] + (tag.map { [$0.rawValue] } ?? [])))
	}

	/// Runs `playlistfind` or `playlistsearch`, checking the server version for the filter, sort and window.
	private func queueQuery(_ name: String, _ filter: MPDFilter, _ sort: MPDSort?, _ window: Range<Int>?) async throws -> [MPDSong] {
		try await requireSupport(for: filter, command: name)
		if sort != nil || window != nil {
			try await require(MPDVersion(0, 24), for: "\(name) with sort or window")
		}
		return try await MPDSong.list(from: execute(Self.query(name, filter, sort: sort, window: window)))
	}
}
