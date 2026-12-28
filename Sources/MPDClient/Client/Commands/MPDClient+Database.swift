import Foundation

// MARK: - Database

/// Database commands.
extension MPDClient {
	/// Lists the songs, directories and playlists in a directory, `""` being the root.
	public func listDirectory(_ path: String = "") async throws -> [MPDDirectoryEntry] {
		try await MPDDirectoryEntry.list(from: execute(MPDCommand("lsinfo", path)))
	}

	/// Lists every file and directory in a directory, including files that are not songs,
	/// straight from the storage rather than the database.
	public func listFiles(_ path: String = "") async throws -> [MPDFileEntry] {
		try await MPDFileEntry.list(from: execute(MPDCommand("listfiles", path)))
	}

	/// Lists the URIs of every song, directory and playlist below a directory, recursively, without metadata.
	///
	/// On a large library this can exceed the server's output buffer; prefer `listDirectory(_:)` or filtered queries.
	public func listAll(_ path: String = "") async throws -> [MPDDirectoryEntry] {
		try await MPDDirectoryEntry.list(from: execute(MPDCommand("listall", path)))
	}

	/// Lists every song, directory and playlist below a directory, recursively, with metadata.
	///
	/// On a large library this can exceed the server's output buffer; prefer `listDirectory(_:)` or filtered queries.
	public func listAllInfo(_ path: String = "") async throws -> [MPDDirectoryEntry] {
		try await MPDDirectoryEntry.list(from: execute(MPDCommand("listallinfo", path)))
	}

	/// Returns the comments stored in a song file by name, including those MPD does not map to tags.
	///
	/// When a name occurs several times, only its last value is returned; to read them all, use the `pairs`
	/// of `execute(MPDCommand("readcomments", uri))`.
	public func comments(for uri: String) async throws -> [String: String] {
		let pairs = try await execute(MPDCommand("readcomments", uri)).pairs
		return Dictionary(pairs.map { ($0.key, $0.value) }) { _, last in last }
	}

	/// Returns the songs that match a filter exactly (case-sensitive by default).
	///
	/// - Parameters:
	///   - filter: The filter expression.
	///   - sort: The result order, or `nil` for database order.
	///   - window: A range of result indices to return, for paging.
	public func find(_ filter: MPDFilter, sort: MPDSort? = nil, window: Range<Int>? = nil) async throws -> [MPDSong] {
		try await requireSupport(for: filter, sort: sort, command: "find")
		return try await MPDSong.list(from: execute(Self.query("find", filter, sort: sort, window: window)))
	}

	/// Returns the songs that match a filter, ignoring case.
	public func search(_ filter: MPDFilter, sort: MPDSort? = nil, window: Range<Int>? = nil) async throws -> [MPDSong] {
		try await requireSupport(for: filter, sort: sort, command: "search")
		return try await MPDSong.list(from: execute(Self.query("search", filter, sort: sort, window: window)))
	}

	/// Adds the songs that match a filter exactly to the queue.
	///
	/// - Parameters:
	///   - filter: The filter expression.
	///   - sort: The order in which the songs are added (MPD 0.22 or later), or `nil` for database order.
	///   - window: A range of result indices to add (MPD 0.22 or later).
	///   - position: Where to insert the songs (MPD 0.23 or later, or 0.23.5 when relative to the
	///     current song), or `nil` for the end.
	public func findAdd(
		_ filter: MPDFilter,
		sort: MPDSort? = nil,
		window: Range<Int>? = nil,
		at position: MPDQueuePosition? = nil
	) async throws {
		try await addMatches("findadd", filter, sort, window, position)
	}

	/// Adds the songs that match a filter, ignoring case, to the queue.
	///
	/// - Parameters:
	///   - filter: The filter expression.
	///   - sort: The order in which the songs are added (MPD 0.22 or later), or `nil` for database order.
	///   - window: A range of result indices to add (MPD 0.22 or later).
	///   - position: Where to insert the songs (MPD 0.23 or later, or 0.23.5 when relative to the
	///     current song), or `nil` for the end.
	public func searchAdd(
		_ filter: MPDFilter,
		sort: MPDSort? = nil,
		window: Range<Int>? = nil,
		at position: MPDQueuePosition? = nil
	) async throws {
		try await addMatches("searchadd", filter, sort, window, position)
	}

	/// Adds the songs that match a filter, ignoring case, to a stored playlist, creating it if needed.
	///
	/// - Parameters:
	///   - name: The stored playlist name.
	///   - filter: The filter expression.
	///   - sort: The order in which the songs are added (MPD 0.22 or later), or `nil` for database order.
	///   - window: A range of result indices to add (MPD 0.22 or later).
	///   - position: Where to insert the songs in the playlist (MPD 0.23.4 or later), or `nil` for the end.
	public func searchAddToPlaylist(
		_ name: String,
		_ filter: MPDFilter,
		sort: MPDSort? = nil,
		window: Range<Int>? = nil,
		at position: Int? = nil
	) async throws {
		try await requireSupport(for: filter, sort: sort, command: "searchaddpl")
		if sort != nil || window != nil {
			try await require(MPDVersion(0, 22), for: "searchaddpl with sort or window")
		}
		if position != nil {
			try await require(MPDVersion(0, 23, 4), for: "searchaddpl with a position")
		}
		try await execute(Self.query(
			"searchaddpl",
			leading: [name],
			filter,
			sort: sort,
			window: window,
			position: position.map(String.init)
		))
	}

	/// Returns the distinct values of a tag, optionally restricted by a filter.
	public func list(_ tag: MPDTag, filter: MPDFilter? = nil) async throws -> [String] {
		try await requireSupport(for: filter, command: "list")
		let arguments = [tag.rawValue] + (filter.map { [$0.expression] } ?? [])
		return try await execute(MPDCommand("list", arguments: arguments)).values(for: tag.rawValue)
	}

	/// Returns the distinct values of a tag grouped by other tags, such as albums by album artist.
	public func list(_ tag: MPDTag, filter: MPDFilter? = nil, groupedBy groups: [MPDTag]) async throws -> [MPDTagGroup] {
		try await requireSupport(for: filter, command: "list")
		var arguments = [tag.rawValue] + (filter.map { [$0.expression] } ?? [])
		for group in groups {
			arguments += ["group", group.rawValue]
		}
		return try await MPDTagGroup.list(from: execute(MPDCommand("list", arguments: arguments)), tag: tag, groupedBy: groups)
	}

	/// Returns the number of songs and their total duration in seconds for a filter.
	public func count(_ filter: MPDFilter) async throws -> (songs: Int, duration: TimeInterval) {
		try await requireSupport(for: filter, command: "count")
		let fields = try await MPDFields(execute(MPDCommand("count", filter.expression)).pairs)
		return (fields.int("songs") ?? 0, fields.double("playtime") ?? 0)
	}

	/// Returns the song count and total duration for each value of a tag, optionally restricted by a filter.
	public func count(_ filter: MPDFilter? = nil, groupedBy tag: MPDTag) async throws -> [MPDCountGroup] {
		try await requireSupport(for: filter, command: "count")
		let arguments = (filter.map { [$0.expression] } ?? []) + ["group", tag.rawValue]
		return try await MPDCountGroup.list(from: execute(MPDCommand("count", arguments: arguments)), groupedBy: tag)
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

	/// Builds a `find`-style command: leading arguments, the filter, then optional sort, window and position.
	static func query(
		_ name: String,
		leading: [String] = [],
		_ filter: MPDFilter,
		sort: MPDSort?,
		window: Range<Int>?,
		position: String? = nil
	) -> MPDCommand {
		var arguments = leading + [filter.expression]
		if let sort {
			arguments += ["sort", sort.argument]
		}
		if let window {
			arguments += ["window", MPDRangeArgument.format(window)]
		}
		if let position {
			arguments += ["position", position]
		}
		return MPDCommand(name, arguments: arguments)
	}

	/// Runs `findadd` or `searchadd`, checking the server version for the filter, sort, window and position.
	private func addMatches(
		_ name: String,
		_ filter: MPDFilter,
		_ sort: MPDSort?,
		_ window: Range<Int>?,
		_ position: MPDQueuePosition?
	) async throws {
		try await requireSupport(for: filter, sort: sort, command: name)
		if sort != nil || window != nil {
			try await require(MPDVersion(0, 22), for: "\(name) with sort or window")
		}
		if let position {
			if position.isRelative {
				try await require(MPDVersion(0, 23, 5), for: "\(name) with a relative position")
			} else {
				try await require(MPDVersion(0, 23), for: "\(name) with a position")
			}
		}
		try await execute(Self.query(name, filter, sort: sort, window: window, position: position?.argument))
	}

	/// Throws `MPDError.unsupportedByServer` when the server is too old for an operator or term in `filter`, or for `sort`.
	func requireSupport(for filter: MPDFilter?, sort: MPDSort? = nil, command: String) async throws {
		if let minimum = filter?.minimumVersion, minimum > MPDVersion(0, 21) {
			try await require(minimum, for: "\(command) with this filter")
		}
		if let minimum = sort?.minimumVersion, minimum > MPDVersion(0, 21) {
			try await require(minimum, for: "\(command) with this sort order")
		}
	}
}
