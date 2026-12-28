import Foundation
@testable import MPDClient
import Testing

/// Tests for parsing responses into models.
struct ModelTests {
	/// Status fields map to typed values; a volume of -1 means no mixer.
	@Test func parsesStatus() throws {
		let status = try MPDStatus(response: response("""
		volume: -1
		repeat: 1
		random: 0
		single: oneshot
		consume: 0
		playlist: 42
		playlistlength: 3
		state: play
		song: 1
		songid: 7
		elapsed: 12.345
		duration: 200.5
		bitrate: 320
		audio: 44100:24:2

		"""))
		#expect(status.volume == nil)
		#expect(status.isRepeating)
		#expect(!status.isRandom)
		#expect(status.single == .oneshot)
		#expect(status.state == .play)
		#expect(status.songID == 7)
		#expect(status.elapsed == 12.345)
		#expect(status.duration == 200.5)
		#expect(status.audioFormat?.sampleRate == 44100)
		#expect(status.audioFormat?.sampleFormat == "24")
		#expect(status.queueVersion == 42)
	}

	/// Older servers report elapsed and duration only in `time`.
	@Test func parsesLegacyTime() throws {
		let status = try MPDStatus(response: response("state: pause\ntime: 30:240\n"))
		#expect(status.elapsed == 30)
		#expect(status.duration == 240)
	}

	/// Song lists split on `file`, keep multi-valued tags and read queue fields.
	@Test func parsesSongs() throws {
		let songs = try MPDSong.list(from: response("""
		file: a/one.flac
		Last-Modified: 2024-05-01T10:00:00Z
		Artist: First
		Artist: Second
		Title: One
		Track: 3/12
		duration: 61.5
		Pos: 0
		Id: 11
		file: b/two.mp3
		Title: Two

		"""))
		#expect(songs.count == 2)
		#expect(songs[0].tags[.artist] == ["First", "Second"])
		#expect(songs[0].trackNumber == 3)
		#expect(songs[0].duration == 61.5)
		#expect(songs[0].queueID == 11)
		#expect(songs[0].id == "queue:11")
		#expect(songs[0].lastModified == Date(timeIntervalSince1970: 1_714_557_600))
		#expect(songs[1].title == "Two")
		#expect(songs[1].id == "b/two.mp3")
	}

	/// MPD 0.25 song properties stay out of the tags, and the playback range is parsed in seconds.
	@Test func parsesSongRangeAndRealURI() throws {
		let songs = try MPDSong.list(from: response("""
		file: album.cue/track0002
		RealUri: album.flac
		Range: 60.500-120.000
		DiscSubtitle: Live
		ReleaseType: album
		file: album.cue/track0003
		Range: 120.000-

		"""))
		#expect(songs[0].realURI == "album.flac")
		#expect(songs[0].tags[MPDTag(rawValue: "RealUri")] == nil)
		#expect(songs[0].rangeStart == 60.5)
		#expect(songs[0].rangeEnd == 120)
		#expect(songs[0].tag(.discSubtitle) == "Live")
		#expect(songs[0].tag(.releaseType) == "album")
		#expect(songs[1].rangeStart == 120)
		#expect(songs[1].rangeEnd == nil)
	}

	/// Files whose names differ only in how an accent is encoded are different songs.
	@Test func distinguishesEquivalentURIs() {
		let composed = MPDSong(uri: "\u{E9}.flac")
		let decomposed = MPDSong(uri: "e\u{301}.flac")
		#expect(composed != decomposed)
		#expect(Set([composed, decomposed, composed]).count == 2)
		var renamed = decomposed
		renamed.uri = composed.uri
		#expect(renamed == composed)
	}

	/// Directory listings mix songs, directories and playlists.
	@Test func parsesDirectoryListing() throws {
		let entries = try MPDDirectoryEntry.list(from: response("""
		directory: Music/Jazz
		Last-Modified: 2024-01-01T00:00:00Z
		file: Music/song.ogg
		Title: Song
		playlist: Music/list.m3u

		"""))
		#expect(entries.map(\.id) == ["directory:Music/Jazz", "file:Music/song.ogg", "playlist:Music/list.m3u"])
	}

	/// Outputs carry their attributes.
	@Test func parsesOutputs() throws {
		let outputs = try response("""
		outputid: 0
		outputname: Speakers
		plugin: alsa
		outputenabled: 1
		attribute: dop=0
		outputid: 1
		outputname: Stream
		outputenabled: 0

		""")
		.groups(startingWith: ["outputid"])
		.compactMap(MPDOutput.init)
		#expect(outputs.count == 2)
		#expect(outputs[0].isEnabled)
		#expect(outputs[0].attributes == ["dop": "0"])
		#expect(!outputs[1].isEnabled)
	}

	/// Malformed output attributes are skipped, and values may be empty or contain `=`.
	@Test func parsesUnusualOutputAttributes() throws {
		let pairs = try response("outputid: 0\nattribute: \nattribute: =x\nattribute: allowed_formats=\nattribute: a=b=c\n").pairs
		#expect(MPDOutput(pairs: pairs)?.attributes == ["allowed_formats": "", "a": "b=c"])
	}
}
