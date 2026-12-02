import Foundation

// MARK: - Stickers

/// Sticker commands.
extension MPDClient {
	/// Returns the value of one sticker, or `nil` when it is not set.
	///
	/// Stickers need a `sticker_file` in the server configuration.
	public func sticker(_ name: String, type: MPDStickerType = .song, uri: String) async throws -> String? {
		try await requireSupport(for: type)
		do {
			return try await MPDStickerParser.stickers(from: execute(MPDCommand("sticker", "get", type.rawValue, uri, name)))[name]
		} catch let MPDError.server(ack) where ack.code == .noExist {
			return nil
		}
	}

	/// Returns every sticker on an object, by name.
	public func stickers(type: MPDStickerType = .song, uri: String) async throws -> [String: String] {
		try await requireSupport(for: type)
		do {
			return try await MPDStickerParser.stickers(from: execute(MPDCommand("sticker", "list", type.rawValue, uri)))
		} catch let MPDError.server(ack) where ack.code == .noExist {
			return [:]
		}
	}

	/// Sets a sticker, replacing any previous value.
	public func setSticker(_ name: String, to value: String, type: MPDStickerType = .song, uri: String) async throws {
		try await requireSupport(for: type)
		try await run("sticker", "set", type.rawValue, uri, name, value)
	}

	/// Adds to an integer sticker, starting from 0 when it is not set (MPD 0.24 or later).
	public func incrementSticker(_ name: String, by amount: Int = 1, type: MPDStickerType = .song, uri: String) async throws {
		try await require(MPDVersion(0, 24), for: amount < 0 ? "sticker dec" : "sticker inc")
		try await run("sticker", amount < 0 ? "dec" : "inc", type.rawValue, uri, name, String(amount.magnitude))
	}

	/// Removes one sticker, or every sticker on the object when `name` is `nil`.
	public func deleteSticker(_ name: String? = nil, type: MPDStickerType = .song, uri: String) async throws {
		try await requireSupport(for: type)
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
		try await requireSupport(for: type)
		let classic: Set<MPDStickerComparison> = [.equal, .lessThan, .greaterThan]
		if sort != nil || window != nil || comparison.map({ !classic.contains($0.0) }) == true {
			try await require(MPDVersion(0, 24), for: "sticker find with sort, window or this comparison")
		}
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
		try await require(MPDVersion(0, 24), for: "stickernames")
		return try await execute(MPDCommand("stickernames")).values(for: "name")
	}

	/// Returns the object types that accept stickers (MPD 0.24 or later).
	public func stickerTypes() async throws -> [MPDStickerType] {
		try await require(MPDVersion(0, 24), for: "stickertypes")
		return try await execute(MPDCommand("stickertypes")).values(for: "stickertype").map(MPDStickerType.init)
	}

	/// Returns each sticker name with the object types it is set on, optionally for one type (MPD 0.24 or later).
	public func stickerNamesAndTypes(type: MPDStickerType? = nil) async throws -> [String: Set<MPDStickerType>] {
		try await require(MPDVersion(0, 24), for: "stickernamestypes")
		let response = try await execute(MPDCommand("stickernamestypes", arguments: type.map { [$0.rawValue] } ?? []))
		var result: [String: Set<MPDStickerType>] = [:]
		for pairs in response.groups(startingWith: ["name"]) {
			let types = pairs.dropFirst().filter { $0.key == "stickertype" }.map { MPDStickerType(rawValue: $0.value) }
			result[pairs[0].value, default: []].formUnion(types)
		}
		return result
	}

	/// Throws when stickers on `type` need a newer server: only song stickers exist before MPD 0.24.
	private func requireSupport(for type: MPDStickerType) async throws {
		if type != .song {
			try await require(MPDVersion(0, 24), for: "stickers on \(type.rawValue)")
		}
	}
}
