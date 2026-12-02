import Foundation

/// Whether the player is playing, paused or stopped.
public enum MPDPlaybackState: String, Sendable, Hashable, CaseIterable {
	/// A song is playing.
	case play

	/// Playback is paused.
	case pause

	/// Playback is stopped.
	case stop
}

/// The `single` and `consume` modes, which also allow a one-shot setting.
public enum MPDOneShotMode: String, Sendable, Hashable, CaseIterable {
	/// The mode is off.
	case off = "0"

	/// The mode is on.
	case on = "1"

	/// The mode applies to the current song only, then turns off.
	case oneshot
}

/// The replay gain mode applied by the server.
public enum MPDReplayGainMode: String, Sendable, Hashable, CaseIterable {
	/// Replay gain is disabled.
	case off

	/// Per-track gain is applied.
	case track

	/// Per-album gain is applied.
	case album

	/// Album gain is applied when the queue plays an album in order, track gain otherwise.
	case auto
}

/// The player and queue state returned by `status`.
public struct MPDStatus: Sendable, Hashable {
	/// The name of the partition this connection uses.
	public var partition: String?

	/// The volume from 0 to 100, or `nil` when the server has no mixer.
	public var volume: Int?

	/// Whether the queue repeats.
	public var isRepeating: Bool

	/// Whether the queue plays in random order.
	public var isRandom: Bool

	/// The single mode: stop or repeat after the current song.
	public var single: MPDOneShotMode

	/// The consume mode: remove songs from the queue once played.
	public var consume: MPDOneShotMode

	/// The queue version, incremented on every queue change; pass it to `queueChanges(since:)`.
	public var queueVersion: Int

	/// The number of entries in the queue.
	public var queueLength: Int

	/// The playback state.
	public var state: MPDPlaybackState

	/// The queue position of the current song.
	public var songPosition: Int?

	/// The queue identifier of the current song.
	public var songID: Int?

	/// The queue position of the next song.
	public var nextSongPosition: Int?

	/// The queue identifier of the next song.
	public var nextSongID: Int?

	/// The elapsed time of the current song in seconds.
	public var elapsed: TimeInterval?

	/// The duration of the current song in seconds.
	public var duration: TimeInterval?

	/// The instantaneous bit rate in kilobits per second.
	public var bitRate: Int?

	/// The crossfade duration in seconds.
	public var crossfade: Int?

	/// The MixRamp threshold in decibels.
	public var mixRampDecibels: Double?

	/// The MixRamp delay in seconds, or `nil` when disabled.
	public var mixRampDelay: Double?

	/// The audio format of the decoded output.
	public var audioFormat: MPDAudioFormat?

	/// The identifier of the running database update job.
	public var updatingDatabaseJob: Int?

	/// The last player error message, cleared by `clearerror`.
	public var error: String?

	/// The name of the stored playlist that was last loaded (MPD 0.24 or later).
	public var lastLoadedPlaylist: String?

	/// Parses the response to `status`.
	init(response: MPDResponse) throws(MPDError) {
		let fields = MPDFields(response.pairs)
		guard let stateValue = fields["state"], let state = MPDPlaybackState(rawValue: stateValue) else {
			throw .malformedResponse("status has no valid state")
		}

		self.state = state
		partition = fields["partition"]
		volume = fields.int("volume").flatMap { $0 < 0 ? nil : $0 }
		isRepeating = fields.bool("repeat") ?? false
		isRandom = fields.bool("random") ?? false
		single = fields["single"].flatMap(MPDOneShotMode.init) ?? .off
		consume = fields["consume"].flatMap(MPDOneShotMode.init) ?? .off
		queueVersion = fields.int("playlist") ?? 0
		queueLength = fields.int("playlistlength") ?? 0
		songPosition = fields.int("song")
		songID = fields.int("songid")
		nextSongPosition = fields.int("nextsong")
		nextSongID = fields.int("nextsongid")
		let time = fields["time"]?.split(separator: ":").compactMap { TimeInterval($0) }
		elapsed = fields.double("elapsed") ?? time?.first
		duration = fields.double("duration") ?? time.flatMap { $0.count == 2 ? $0[1] : nil }
		bitRate = fields.int("bitrate")
		crossfade = fields.int("xfade")
		mixRampDecibels = fields.double("mixrampdb")
		mixRampDelay = fields.double("mixrampdelay").flatMap { $0.isNaN ? nil : $0 }
		audioFormat = fields["audio"].map(MPDAudioFormat.init)
		updatingDatabaseJob = fields.int("updating_db")
		error = fields["error"]
		lastLoadedPlaylist = fields["lastloadedplaylist"]
	}
}

/// Database and playback statistics returned by `stats`.
public struct MPDStats: Sendable, Hashable {
	/// The number of distinct artists.
	public var artists: Int

	/// The number of distinct albums.
	public var albums: Int

	/// The number of songs.
	public var songs: Int

	/// The daemon uptime in seconds.
	public var uptime: TimeInterval

	/// The time spent playing in seconds.
	public var playTime: TimeInterval

	/// The sum of all song durations in seconds.
	public var databasePlayTime: TimeInterval

	/// The time of the last database update.
	public var databaseUpdated: Date?

	/// Parses the response to `stats`.
	init(response: MPDResponse) {
		let fields = MPDFields(response.pairs)
		artists = fields.int("artists") ?? 0
		albums = fields.int("albums") ?? 0
		songs = fields.int("songs") ?? 0
		uptime = fields.double("uptime") ?? 0
		playTime = fields.double("playtime") ?? 0
		databasePlayTime = fields.double("db_playtime") ?? 0
		databaseUpdated = fields.timestamp("db_update")
	}
}

/// An audio output configured on the server.
public struct MPDOutput: Sendable, Hashable, Identifiable {
	/// The output identifier used by `enableoutput` and related commands.
	public var id: Int

	/// The configured output name.
	public var name: String

	/// The output plugin, such as `alsa` or `httpd`.
	public var plugin: String?

	/// Whether the output is enabled.
	public var isEnabled: Bool

	/// Runtime attributes such as `dop`, from `attribute: key=value` lines.
	public var attributes: [String: String]

	/// Parses one output from a group of pairs that starts with `outputid`.
	init?(pairs: [MPDPair]) {
		let fields = MPDFields(pairs)
		guard let id = fields.int("outputid") else {
			return nil
		}

		self.id = id
		name = fields["outputname"] ?? ""
		plugin = fields["plugin"]
		isEnabled = fields.bool("outputenabled") ?? false
		var attributes: [String: String] = [:]
		for pair in pairs where pair.key == "attribute" {
			let parts = pair.value.split(separator: "=", maxSplits: 1).map(String.init)
			attributes[parts[0]] = parts.count > 1 ? parts[1] : ""
		}
		self.attributes = attributes
	}
}

/// A stored playlist on the server.
public struct MPDStoredPlaylist: Sendable, Hashable, Identifiable {
	/// The playlist name.
	public var name: String

	/// The time the playlist was last modified.
	public var lastModified: Date?

	/// The playlist name, unique on the server.
	public var id: String {
		name
	}

	/// Creates a stored playlist description.
	public init(name: String, lastModified: Date? = nil) {
		self.name = name
		self.lastModified = lastModified
	}
}

/// One entry of a directory listing from `lsinfo`.
public enum MPDDirectoryEntry: Sendable, Hashable, Identifiable {
	/// A song file.
	case song(MPDSong)

	/// A subdirectory, with its path relative to the music directory.
	case directory(path: String, lastModified: Date?)

	/// A playlist file.
	case playlist(MPDStoredPlaylist)

	/// The entry path, unique within a listing.
	public var id: String {
		switch self {
			case let .song(song):
				"file:" + song.uri

			case let .directory(path, _):
				"directory:" + path

			case let .playlist(playlist):
				"playlist:" + playlist.name
		}
	}

	/// Parses every entry of a directory listing.
	static func list(from response: MPDResponse) -> [MPDDirectoryEntry] {
		response.groups(startingWith: ["file", "directory", "playlist"]).compactMap { pairs in
			let fields = MPDFields(pairs.dropFirst())
			switch pairs[0].key.lowercased() {
				case "file":
					return MPDSong(pairs: pairs).map(MPDDirectoryEntry.song)

				case "directory":
					return .directory(path: pairs[0].value, lastModified: fields.date("Last-Modified"))

				default:
					return .playlist(MPDStoredPlaylist(name: pairs[0].value, lastModified: fields.date("Last-Modified")))
			}
		}
	}
}
