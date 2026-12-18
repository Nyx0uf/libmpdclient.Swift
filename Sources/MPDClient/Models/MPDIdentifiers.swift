/// The protocol version announced in the server greeting, such as `0.24.0`.
public struct MPDVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
	/// The major version component.
	public let major: Int

	/// The minor version component.
	public let minor: Int

	/// The patch version component.
	public let patch: Int

	/// Creates a version from its components.
	public init(_ major: Int, _ minor: Int, _ patch: Int = 0) {
		self.major = major
		self.minor = minor
		self.patch = patch
	}

	/// Parses a dotted version string; missing components default to 0.
	public init?(_ string: some StringProtocol) {
		let parts = string.split(separator: ".").map { Int($0) }
		guard (1...3).contains(parts.count), let major = parts[0] else {
			return nil
		}

		let minor = parts.count > 1 ? parts[1] : 0
		let patch = parts.count > 2 ? parts[2] : 0
		guard let minor, let patch else {
			return nil
		}

		self.init(major, minor, patch)
	}

	/// The version in dotted form.
	public var description: String {
		"\(major).\(minor).\(patch)"
	}

	/// Orders versions by major, then minor, then patch.
	public static func < (lhs: MPDVersion, rhs: MPDVersion) -> Bool {
		(lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
	}
}

/// A metadata tag name. Unknown tags are preserved; known tags use MPD's canonical spelling.
public struct MPDTag: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
	/// The canonical tag name as MPD spells it.
	public let rawValue: String

	/// Creates a tag, mapping known names to their canonical spelling regardless of case.
	public init(rawValue: String) {
		self.rawValue = Self.canonical[rawValue.lowercased()] ?? rawValue
	}

	/// The tag name.
	public var description: String {
		rawValue
	}

	/// The artist name.
	public static let artist = MPDTag(rawValue: "Artist")

	/// The artist name used for sorting.
	public static let artistSort = MPDTag(rawValue: "ArtistSort")

	/// The album name.
	public static let album = MPDTag(rawValue: "Album")

	/// The album name used for sorting.
	public static let albumSort = MPDTag(rawValue: "AlbumSort")

	/// The album artist name.
	public static let albumArtist = MPDTag(rawValue: "AlbumArtist")

	/// The album artist name used for sorting.
	public static let albumArtistSort = MPDTag(rawValue: "AlbumArtistSort")

	/// The song title.
	public static let title = MPDTag(rawValue: "Title")

	/// The song title used for sorting.
	public static let titleSort = MPDTag(rawValue: "TitleSort")

	/// The track number, possibly in `N/TOTAL` form.
	public static let track = MPDTag(rawValue: "Track")

	/// The stream or station name.
	public static let name = MPDTag(rawValue: "Name")

	/// The genre.
	public static let genre = MPDTag(rawValue: "Genre")

	/// The mood.
	public static let mood = MPDTag(rawValue: "Mood")

	/// The release date, usually a year.
	public static let date = MPDTag(rawValue: "Date")

	/// The original release date.
	public static let originalDate = MPDTag(rawValue: "OriginalDate")

	/// The composer.
	public static let composer = MPDTag(rawValue: "Composer")

	/// The composer name used for sorting.
	public static let composerSort = MPDTag(rawValue: "ComposerSort")

	/// The performer.
	public static let performer = MPDTag(rawValue: "Performer")

	/// The conductor.
	public static let conductor = MPDTag(rawValue: "Conductor")

	/// The work this song belongs to.
	public static let work = MPDTag(rawValue: "Work")

	/// The ensemble.
	public static let ensemble = MPDTag(rawValue: "Ensemble")

	/// The movement name.
	public static let movement = MPDTag(rawValue: "Movement")

	/// The movement number.
	public static let movementNumber = MPDTag(rawValue: "MovementNumber")

	/// Whether players should show the work and movement instead of the title.
	public static let showMovement = MPDTag(rawValue: "ShowMovement")

	/// The recording location.
	public static let location = MPDTag(rawValue: "Location")

	/// The content group.
	public static let grouping = MPDTag(rawValue: "Grouping")

	/// A free-form comment.
	public static let comment = MPDTag(rawValue: "Comment")

	/// The disc number, possibly in `N/TOTAL` form.
	public static let disc = MPDTag(rawValue: "Disc")

	/// The disc subtitle in a multi-disc album (MPD 0.25 or later).
	public static let discSubtitle = MPDTag(rawValue: "DiscSubtitle")

	/// The record label.
	public static let label = MPDTag(rawValue: "Label")

	/// The MusicBrainz artist identifier.
	public static let musicBrainzArtistID = MPDTag(rawValue: "MUSICBRAINZ_ARTISTID")

	/// The MusicBrainz album identifier.
	public static let musicBrainzAlbumID = MPDTag(rawValue: "MUSICBRAINZ_ALBUMID")

	/// The MusicBrainz album artist identifier.
	public static let musicBrainzAlbumArtistID = MPDTag(rawValue: "MUSICBRAINZ_ALBUMARTISTID")

	/// The MusicBrainz track identifier.
	public static let musicBrainzTrackID = MPDTag(rawValue: "MUSICBRAINZ_TRACKID")

	/// The MusicBrainz release track identifier.
	public static let musicBrainzReleaseTrackID = MPDTag(rawValue: "MUSICBRAINZ_RELEASETRACKID")

	/// The MusicBrainz release group identifier.
	public static let musicBrainzReleaseGroupID = MPDTag(rawValue: "MUSICBRAINZ_RELEASEGROUPID")

	/// The MusicBrainz work identifier.
	public static let musicBrainzWorkID = MPDTag(rawValue: "MUSICBRAINZ_WORKID")

	/// The release type as MusicBrainz defines it, such as `album` or `single` (MPD 0.25 or later).
	public static let releaseType = MPDTag(rawValue: "ReleaseType")

	/// Canonical spellings of known tags, keyed by lowercased name.
	private static let canonical: [String: String] = Dictionary(
		uniqueKeysWithValues: [
			"Artist",
			"ArtistSort",
			"Album",
			"AlbumSort",
			"AlbumArtist",
			"AlbumArtistSort",
			"Title",
			"TitleSort",
			"Track",
			"Name",
			"Genre",
			"Mood",
			"Date",
			"OriginalDate",
			"Composer",
			"ComposerSort",
			"Performer",
			"Conductor",
			"Work",
			"Ensemble",
			"Movement",
			"MovementNumber",
			"ShowMovement",
			"Location",
			"Grouping",
			"Comment",
			"Disc",
			"DiscSubtitle",
			"Label",
			"MUSICBRAINZ_ARTISTID",
			"MUSICBRAINZ_ALBUMID",
			"MUSICBRAINZ_ALBUMARTISTID",
			"MUSICBRAINZ_TRACKID",
			"MUSICBRAINZ_RELEASETRACKID",
			"MUSICBRAINZ_RELEASEGROUPID",
			"MUSICBRAINZ_WORKID",
			"ReleaseType"
		].map { ($0.lowercased(), $0) }
	)
}

/// A server subsystem reported by `idle` when it changes.
public struct MPDSubsystem: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
	/// The subsystem name as the server spells it.
	public let rawValue: String

	/// Creates a subsystem from its protocol name.
	public init(rawValue: String) {
		self.rawValue = rawValue
	}

	/// The subsystem name.
	public var description: String {
		rawValue
	}

	/// The song database changed after an update.
	public static let database = MPDSubsystem(rawValue: "database")

	/// A database update started or finished.
	public static let update = MPDSubsystem(rawValue: "update")

	/// A stored playlist changed.
	public static let storedPlaylist = MPDSubsystem(rawValue: "stored_playlist")

	/// The queue changed.
	public static let queue = MPDSubsystem(rawValue: "playlist")

	/// The player started, stopped, paused, seeked or changed song.
	public static let player = MPDSubsystem(rawValue: "player")

	/// The volume changed.
	public static let mixer = MPDSubsystem(rawValue: "mixer")

	/// An audio output was added, removed, enabled or disabled.
	public static let output = MPDSubsystem(rawValue: "output")

	/// Playback options such as repeat or random changed.
	public static let options = MPDSubsystem(rawValue: "options")

	/// A partition was added, removed or changed.
	public static let partition = MPDSubsystem(rawValue: "partition")

	/// A sticker changed.
	public static let sticker = MPDSubsystem(rawValue: "sticker")

	/// A client subscribed to or unsubscribed from a channel.
	public static let subscription = MPDSubsystem(rawValue: "subscription")

	/// A message arrived on a subscribed channel.
	public static let message = MPDSubsystem(rawValue: "message")

	/// A neighbor was found or lost.
	public static let neighbor = MPDSubsystem(rawValue: "neighbor")

	/// The mount list changed.
	public static let mount = MPDSubsystem(rawValue: "mount")
}

/// An optional protocol behavior negotiated with `protocol` (MPD 0.24 or later).
public struct MPDProtocolFeature: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
	/// The feature name as the server spells it.
	public let rawValue: String

	/// Creates a feature from its protocol name.
	public init(rawValue: String) {
		self.rawValue = rawValue
	}

	/// The feature name.
	public var description: String {
		rawValue
	}

	/// Leaves stored playlists out of `lsinfo` listings of the root directory.
	public static let hidePlaylistsInRoot = MPDProtocolFeature(rawValue: "hide_playlists_in_root")
}
