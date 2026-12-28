import Foundation

/// An audio format in MPD's `samplerate:bits:channels` notation, such as `44100:16:2`.
public struct MPDAudioFormat: Sendable, Hashable, CustomStringConvertible {
	/// The format string as the server sent it.
	public let rawValue: String

	/// The sample rate in hertz, or `nil` when unknown or not numeric.
	public let sampleRate: Int?

	/// The sample format: a bit depth such as `16`, `f` for floating point, or `dsd`.
	public let sampleFormat: String?

	/// The number of channels, or `nil` when unknown.
	public let channels: Int?

	/// Parses a format string; fields that are missing or `*` become `nil`.
	public init(_ rawValue: String) {
		self.rawValue = rawValue
		let parts = rawValue.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
		sampleRate = parts.count == 3 ? Int(parts[0]) : nil
		sampleFormat = parts.count == 3 && parts[1] != "*" ? parts[1] : nil
		channels = parts.count == 3 ? Int(parts[2]) : nil
	}

	/// The format string.
	public var description: String {
		rawValue
	}
}

/// A string compared by its bytes, unlike `String`, which treats canonically equivalent texts as equal.
private struct ExactString: Sendable, Hashable {
	/// The text.
	var value: String

	/// Whether both texts have the same UTF-8 bytes.
	static func == (lhs: ExactString, rhs: ExactString) -> Bool {
		lhs.value.utf8.elementsEqual(rhs.value.utf8)
	}

	/// Hashes the UTF-8 bytes.
	func hash(into hasher: inout Hasher) {
		var value = value
		value.withUTF8 { bytes in
			hasher.combine(bytes.count)
			hasher.combine(bytes: UnsafeRawBufferPointer(bytes))
		}
	}
}

/// A song from the database, a stored playlist or the queue.
public struct MPDSong: Sendable, Hashable, Identifiable {
	/// The song URI, relative to the music directory or a remote URL.
	///
	/// Songs compare it byte by byte, as the server does: two files may differ only in how an accent is encoded.
	public var uri: String {
		get {
			exactURI.value
		}
		set {
			exactURI.value = newValue
		}
	}

	/// The storage of ``uri``, which keeps the synthesized comparison of songs exact.
	private var exactURI: ExactString

	/// The tag values by tag; multi-valued tags keep every value in order.
	public var tags: [MPDTag: [String]]

	/// The duration in seconds, when known.
	public var duration: TimeInterval?

	/// The file modification time.
	public var lastModified: Date?

	/// The time the song was added to the database (MPD 0.24 or later).
	public var added: Date?

	/// The decoded audio format of the file.
	public var format: MPDAudioFormat?

	/// The played portion for CUE tracks, as the server sent it in `START-END` seconds.
	public var range: String?

	/// For a song that refers to part of another file, such as a CUE sheet track, the URI of that file (MPD 0.25 or later).
	public var realURI: String?

	/// The zero-based queue position, for queue entries only.
	public var position: Int?

	/// The queue entry identifier, stable while the entry stays in the queue.
	public var queueID: Int?

	/// The queue priority from 0 to 255, for queue entries only.
	public var priority: Int?

	/// A stable identity: the queue identifier for queue entries, otherwise the URI.
	public var id: String {
		queueID.map { "queue:\($0)" } ?? uri
	}

	/// Creates a song with the given URI and tags.
	public init(uri: String, tags: [MPDTag: [String]] = [:]) {
		exactURI = ExactString(value: uri)
		self.tags = tags
	}

	/// Returns the first value of a tag.
	public func tag(_ tag: MPDTag) -> String? {
		tags[tag]?.first
	}

	/// The title, falling back to the stream name.
	public var title: String? {
		tag(.title) ?? tag(.name)
	}

	/// The first artist.
	public var artist: String? {
		tag(.artist)
	}

	/// The album name.
	public var album: String? {
		tag(.album)
	}

	/// The album artist, falling back to the artist.
	public var albumArtist: String? {
		tag(.albumArtist) ?? tag(.artist)
	}

	/// The track number without any `/TOTAL` suffix.
	public var trackNumber: Int? {
		tag(.track).flatMap(Self.leadingNumber)
	}

	/// The start of ``range`` in seconds.
	public var rangeStart: TimeInterval? {
		rangeBounds?.start
	}

	/// The end of ``range`` in seconds, or `nil` when the range is open and plays to the end of the song.
	public var rangeEnd: TimeInterval? {
		rangeBounds?.end
	}

	/// The disc number without any `/TOTAL` suffix.
	public var discNumber: Int? {
		tag(.disc).flatMap(Self.leadingNumber)
	}

	/// Keys that describe the song itself rather than a metadata tag.
	static let propertyKeys: Set<String> = [
		"file",
		"last-modified",
		"added",
		"format",
		"time",
		"duration",
		"range",
		"realuri",
		"pos",
		"id",
		"prio"
	]

	/// Parses one song from a group of pairs that starts with `file`.
	init?(pairs: some Collection<MPDPair>) {
		guard let first = pairs.first, first.key.lowercased() == "file" else {
			return nil
		}

		let fields = MPDFields(pairs)
		self.init(uri: first.value)
		for pair in pairs.dropFirst() where !Self.propertyKeys.contains(pair.key.lowercased()) {
			tags[MPDTag(rawValue: pair.key), default: []].append(pair.value)
		}
		duration = fields.double("duration") ?? fields.double("Time")
		lastModified = fields.date("Last-Modified")
		added = fields.date("Added")
		format = fields["Format"].map(MPDAudioFormat.init)
		range = fields["Range"]
		realURI = fields["RealUri"]
		position = fields.int("Pos")
		queueID = fields.int("Id")
		priority = fields.int("Prio")
	}

	/// Parses every song in a response.
	static func list(from response: MPDResponse) -> [MPDSong] {
		response.groups(startingWith: ["file"]).compactMap { MPDSong(pairs: $0) }
	}

	/// The bounds of ``range`` parsed from `START-END` or `START-`, or `nil` when it is missing or malformed.
	private var rangeBounds: (start: TimeInterval, end: TimeInterval?)? {
		guard let range, let separator = range.firstIndex(of: "-"), let start = TimeInterval(range[..<separator]) else {
			return nil
		}

		let endText = range[range.index(after: separator)...]
		if endText.isEmpty {
			return (start, nil)
		}

		guard let end = TimeInterval(endText) else {
			return nil
		}

		return (start, end)
	}

	/// Parses the number before an optional `/` in values such as `3/12`.
	private static func leadingNumber(_ value: String) -> Int? {
		Int(value.prefix { $0 != "/" }.trimmingCharacters(in: .whitespaces))
	}
}
