/// The kind of object a sticker is attached to.
public struct MPDStickerType: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
	/// The type name as the protocol spells it: `song`, `playlist` or a tag name.
	public let rawValue: String

	/// Creates a sticker type from its protocol name.
	public init(rawValue: String) {
		self.rawValue = rawValue
	}

	/// The type name.
	public var description: String {
		rawValue
	}

	/// Stickers on songs, identified by URI.
	public static let song = MPDStickerType(rawValue: "song")

	/// Stickers on stored playlists, identified by name (MPD 0.24 or later).
	public static let playlist = MPDStickerType(rawValue: "playlist")

	/// Stickers on tag values, such as an album name, identified by the value (MPD 0.24 or later).
	public static func tag(_ tag: MPDTag) -> MPDStickerType {
		MPDStickerType(rawValue: tag.rawValue)
	}
}

/// Comparisons for `sticker find`.
public enum MPDStickerComparison: String, Sendable, Hashable, CaseIterable {
	/// String equality.
	case equal = "="

	/// String ordering below the value.
	case lessThan = "<"

	/// String ordering above the value.
	case greaterThan = ">"

	/// Integer equality (MPD 0.24 or later).
	case equalInteger = "eq"

	/// Integer ordering below the value (MPD 0.24 or later).
	case lessThanInteger = "lt"

	/// Integer ordering above the value (MPD 0.24 or later).
	case greaterThanInteger = "gt"

	/// Substring match (MPD 0.24 or later).
	case contains

	/// Prefix match (MPD 0.24 or later).
	case startsWith = "starts_with"
}

/// Sort order for `sticker find` results (MPD 0.24 or later).
public enum MPDStickerSort: Sendable, Hashable {
	/// Orders by object URI or name.
	case uri(descending: Bool = false)

	/// Orders by sticker value as a string.
	case value(descending: Bool = false)

	/// Orders by sticker value as an integer.
	case integerValue(descending: Bool = false)

	/// The `sort` argument value, prefixed with `-` for descending order.
	var argument: String {
		switch self {
			case let .uri(descending):
				(descending ? "-" : "") + "uri"

			case let .value(descending):
				(descending ? "-" : "") + "value"

			case let .integerValue(descending):
				(descending ? "-" : "") + "value_int"
		}
	}
}

/// One object found by `sticker find`, with the value of the sticker searched for.
public struct MPDStickerMatch: Sendable, Hashable, Identifiable {
	/// The song URI, playlist name or tag value the sticker is attached to.
	public var uri: String

	/// The sticker value.
	public var value: String

	/// The object URI, unique within one result.
	public var id: String {
		uri
	}

	/// Creates a match.
	public init(uri: String, value: String) {
		self.uri = uri
		self.value = value
	}
}

/// Parsing of `sticker` responses.
enum MPDStickerParser {
	/// Parses every `sticker: name=value` line into a dictionary; later duplicates win.
	static func stickers(from response: MPDResponse) -> [String: String] {
		var stickers: [String: String] = [:]
		for value in response.values(for: "sticker") {
			let (name, stickerValue) = split(value)
			stickers[name] = stickerValue
		}
		return stickers
	}

	/// Parses `sticker find` results: each object line (`file`, `playlist` or a tag) followed by its sticker.
	static func matches(from response: MPDResponse) -> [MPDStickerMatch] {
		var matches: [MPDStickerMatch] = []
		var uri: String?
		for pair in response.pairs {
			if pair.key == "sticker" {
				if let current = uri {
					matches.append(MPDStickerMatch(uri: current, value: split(pair.value).value))
					uri = nil
				}
			} else {
				uri = pair.value
			}
		}
		return matches
	}

	/// Splits `name=value` at the first `=`, even when a combining mark follows it; a missing `=` gives an empty value.
	private static func split(_ text: String) -> (name: String, value: String) {
		let scalars = text.unicodeScalars
		guard let equals = scalars.firstIndex(of: "=") else {
			return (text, "")
		}

		return (String(scalars[..<equals]), String(scalars[scalars.index(after: equals)...]))
	}
}
