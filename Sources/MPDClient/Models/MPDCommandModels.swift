import Foundation

/// Where songs are inserted into the queue.
///
/// An integer literal is an absolute position, so `add(uri, at: 3)` inserts at position 3.
/// The minimum MPD version depends on the command; each method documents its own.
public enum MPDQueuePosition: Sendable, Hashable, ExpressibleByIntegerLiteral {
	/// An absolute, zero-based queue position.
	case position(Int)

	/// An offset after the current song: 0 inserts right after it.
	case afterCurrent(Int)

	/// An offset before the current song: 0 inserts right before it.
	case beforeCurrent(Int)

	/// Creates an absolute position from an integer literal.
	public init(integerLiteral value: Int) {
		self = .position(value)
	}

	/// Whether the position is relative to the current song, which some commands support only on newer servers.
	var isRelative: Bool {
		if case .position = self {
			return false
		}
		return true
	}

	/// The position argument, such as `3`, `+0` or `-1`.
	var argument: String {
		switch self {
			case let .position(position):
				String(position)

			case let .afterCurrent(offset):
				"+\(offset)"

			case let .beforeCurrent(offset):
				"-\(offset)"
		}
	}

	/// The position of the `index`-th song of a batch inserted at this position, keeping the batch in order.
	func advanced(by index: Int) -> MPDQueuePosition {
		switch self {
			case let .position(position):
				.position(position + index)

			case let .afterCurrent(offset):
				.afterCurrent(offset + index)

			case .beforeCurrent:
				// Each song lands right before the current song, so after the previous one.
				self
		}
	}
}

/// How `save` treats an existing stored playlist (MPD 0.24 or later for modes other than `create`).
public enum MPDSaveMode: String, Sendable, Hashable, CaseIterable {
	/// Creates a new playlist; fails if it exists.
	case create

	/// Appends the queue to an existing playlist.
	case append

	/// Replaces the contents of an existing playlist.
	case replace
}

/// One group of `list` results, such as the albums of one album artist.
public struct MPDTagGroup: Sendable, Hashable {
	/// The values of the grouping tags that apply to this group.
	public var group: [MPDTag: String]

	/// The distinct values of the listed tag within the group.
	public var values: [String]

	/// Creates a group.
	public init(group: [MPDTag: String], values: [String]) {
		self.group = group
		self.values = values
	}

	/// Parses a grouped `list` response, where group lines precede the values they apply to.
	static func list(from response: MPDResponse, tag: MPDTag, groupedBy groups: [MPDTag]) -> [MPDTagGroup] {
		let groupTags = Set(groups)
		var result: [MPDTagGroup] = []
		var current: [MPDTag: String] = [:]
		var startsNewGroup = true
		for pair in response.pairs {
			let pairTag = MPDTag(rawValue: pair.key)
			if pairTag == tag {
				if startsNewGroup || result.isEmpty {
					result.append(MPDTagGroup(group: current, values: []))
					startsNewGroup = false
				}
				result[result.count - 1].values.append(pair.value)
			} else if groupTags.contains(pairTag) {
				current[pairTag] = pair.value
				startsNewGroup = true
			}
		}
		return result
	}
}

/// The song count and total duration of one group of `count` results.
public struct MPDCountGroup: Sendable, Hashable {
	/// The value of the grouping tag.
	public var value: String

	/// The number of songs in the group.
	public var songs: Int

	/// The total duration of the group's songs, in seconds.
	public var duration: TimeInterval

	/// Creates a count group.
	public init(value: String, songs: Int, duration: TimeInterval) {
		self.value = value
		self.songs = songs
		self.duration = duration
	}

	/// Parses a grouped `count` response.
	static func list(from response: MPDResponse, groupedBy tag: MPDTag) -> [MPDCountGroup] {
		var result: [MPDCountGroup] = []
		for pair in response.pairs {
			switch pair.key.lowercased() {
				case "songs":
					if !result.isEmpty {
						result[result.count - 1].songs = Int(pair.value) ?? 0
					}

				case "playtime":
					if !result.isEmpty {
						result[result.count - 1].duration = TimeInterval(pair.value) ?? 0
					}

				default:
					if MPDTag(rawValue: pair.key) == tag {
						result.append(MPDCountGroup(value: pair.value, songs: 0, duration: 0))
					}
			}
		}
		return result
	}
}

/// A file or directory from `listfiles`, including files that are not songs.
public struct MPDFileEntry: Sendable, Hashable, Identifiable {
	/// The name relative to the listed directory.
	public var name: String

	/// Whether the entry is a directory.
	public var isDirectory: Bool

	/// The file size in bytes, for files.
	public var size: Int?

	/// The modification time.
	public var lastModified: Date?

	/// The entry name, unique within one listing.
	public var id: String {
		(isDirectory ? "directory:" : "file:") + name
	}

	/// Creates a file entry.
	public init(name: String, isDirectory: Bool, size: Int? = nil, lastModified: Date? = nil) {
		self.name = name
		self.isDirectory = isDirectory
		self.size = size
		self.lastModified = lastModified
	}

	/// Parses the response to `listfiles`.
	static func list(from response: MPDResponse) -> [MPDFileEntry] {
		response.groups(startingWith: ["file", "directory"]).map { pairs in
			let fields = MPDFields(pairs.dropFirst())
			return MPDFileEntry(
				name: pairs[0].value,
				isDirectory: pairs[0].key.lowercased() == "directory",
				size: fields.int("size"),
				lastModified: fields.date("Last-Modified")
			)
		}
	}
}

/// A decoder plugin and the file types it handles.
public struct MPDDecoderPlugin: Sendable, Hashable, Identifiable {
	/// The plugin name, such as `flac` or `ffmpeg`.
	public var name: String

	/// The file name suffixes the plugin decodes.
	public var suffixes: [String]

	/// The MIME types the plugin decodes.
	public var mimeTypes: [String]

	/// The plugin name, unique on the server.
	public var id: String {
		name
	}

	/// Creates a decoder plugin description.
	public init(name: String, suffixes: [String] = [], mimeTypes: [String] = []) {
		self.name = name
		self.suffixes = suffixes
		self.mimeTypes = mimeTypes
	}

	/// Parses the response to `decoders`.
	static func list(from response: MPDResponse) -> [MPDDecoderPlugin] {
		response.groups(startingWith: ["plugin"]).map { pairs in
			let rest = pairs.dropFirst()
			return MPDDecoderPlugin(
				name: pairs[0].value,
				suffixes: rest.filter { $0.key == "suffix" }.map(\.value),
				mimeTypes: rest.filter { $0.key == "mime_type" }.map(\.value)
			)
		}
	}
}

/// A queue entry that changed, as reported by `plchangesposid`.
public struct MPDQueueChange: Sendable, Hashable {
	/// The entry's current queue position.
	public var position: Int

	/// The entry's queue identifier.
	public var id: Int

	/// Creates a queue change.
	public init(position: Int, id: Int) {
		self.position = position
		self.id = id
	}

	/// Parses the response to `plchangesposid`.
	static func list(from response: MPDResponse) -> [MPDQueueChange] {
		response.groups(startingWith: ["cpos"]).compactMap { pairs in
			let fields = MPDFields(pairs)
			guard let position = fields.int("cpos"), let id = fields.int("Id") else {
				return nil
			}

			return MPDQueueChange(position: position, id: id)
		}
	}
}
