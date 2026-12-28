import Foundation
@testable import MPDClient
import Testing

/// Tests for the queue, database, playlist and connection commands added for protocol completeness.
struct ExtendedCommandTests {
	/// Commands newer than the server fail locally, without being sent.
	@Test func rejectsCommandsNewerThanServer() async throws {
		let (client, transport) = scriptedClient([], greeting: "OK MPD 0.22.0\n")
		await #expect(throws: MPDError.unsupportedByServer(
			command: "playlistlength",
			minimumVersion: MPDVersion(0, 24),
			serverVersion: MPDVersion(0, 22)
		)) {
			try await client.playlistLength("Mix")
		}
		await #expect(throws: MPDError.self) {
			try await client.add("a.flac", at: .afterCurrent(0))
		}
		// MPD 0.22.0 predates `binarylimit`, so nothing at all reaches the server.
		#expect(transport.sent.isEmpty)
	}

	/// Optional arguments are sent from the first MPD version that accepts them, and fail locally before.
	@Test(arguments: VersionedCommand.all)
	func checksArgumentVersions(_ command: VersionedCommand) async throws {
		let (older, olderTransport) = scriptedClient([], greeting: "OK MPD \(command.previous)\n")
		let error = await #expect(throws: MPDError.self) {
			try await command.run(older)
		}
		guard case let .unsupportedByServer(_, minimumVersion, _) = error else {
			Issue.record("Unexpected error: \(String(describing: error))")
			return
		}

		#expect(minimumVersion == command.minimum)
		#expect(!olderTransport.sent.contains(command.request))

		let (newer, newerTransport) = scriptedClient(
			[.init(request: command.request, reply: [command.reply])],
			greeting: "OK MPD \(command.minimum)\n",
			hasBinaryLimit: command.minimum >= MPDVersion(0, 22, 4)
		)
		try await command.run(newer)
		#expect(newerTransport.sent.last == command.request)
	}

	/// An absolute `addid` position works on every supported server.
	@Test func addsSongAtAbsolutePositionOnOldServers() async throws {
		let (client, _) = scriptedClient(
			[.init(request: "addid \"a\" \"3\"\n", reply: ["Id: 7\nOK\n"])],
			greeting: "OK MPD 0.21.0\n",
			hasBinaryLimit: false
		)
		#expect(try await client.addSong("a", at: 3) == 7)
	}

	/// Items added together keep their order, whatever the position and however many songs a directory adds.
	@Test func addsBatchesInOrder() async throws {
		let (client, _) = scriptedClient([
			.init(
				request: "command_list_ok_begin\nadd \"b\" \"+0\"\nadd \"a\" \"+0\"\ncommand_list_end\n",
				reply: ["list_OK\nlist_OK\nOK\n"]
			),
			.init(
				request: "command_list_ok_begin\nadd \"a\" \"-0\"\nadd \"b\" \"-0\"\ncommand_list_end\n",
				reply: ["list_OK\nlist_OK\nOK\n"]
			),
			.init(request: "command_list_ok_begin\nadd \"b\" \"3\"\nadd \"a\" \"3\"\ncommand_list_end\n", reply: ["list_OK\nlist_OK\nOK\n"])
		])
		try await client.add(["a", "b"], at: .afterCurrent(0))
		try await client.add(["a", "b"], at: .beforeCurrent(0))
		try await client.add(["a", "b"], at: 3)
	}

	/// Large batches are split so each command list stays below about 1 MiB.
	@Test func splitsLargeBatches() async throws {
		let long = String(repeating: "x", count: 400_000)
		let line = "add \"\(long)\"\n"
		let (client, transport) = scriptedClient([
			.init(request: "command_list_ok_begin\n" + line + line + "command_list_end\n", reply: ["list_OK\nlist_OK\nOK\n"]),
			.init(request: line, reply: ["OK\n"])
		])
		try await client.executeBatched(Array(repeating: MPDCommand("add", long), count: 3))
		#expect(transport.sent.count == 3)
	}

	/// The request for one page of the queue, and its reply for a queue `version` with entries at `positions`.
	private static func queuePage(from start: Int, version: Int, positions: Range<Int>) -> ScriptedTransport.Step {
		let songs = positions.map { "file: \($0).flac\nPos: \($0)\nId: \($0)\n" }.joined()
		return .init(
			request: "command_list_ok_begin\nstatus\nplaylistinfo \"\(start):\(start + 2000)\"\ncommand_list_end\n",
			reply: ["playlist: \(version)\nstate: stop\nlist_OK\n\(songs)list_OK\nOK\n"]
		)
	}

	/// The queue is fetched in pages until a short page arrives.
	@Test func pagesTheQueue() async throws {
		let (client, _) = scriptedClient([
			Self.queuePage(from: 0, version: 1, positions: 0..<2000),
			Self.queuePage(from: 2000, version: 1, positions: 2000..<2001)
		])
		#expect(try await client.queue().map(\.queueID) == Array(0..<2001))
	}

	/// A queue that changes between two pages, or shrinks below the next page, is fetched again.
	@Test func refetchesQueueChangedBetweenPages() async throws {
		var shrunk = Self.queuePage(from: 2000, version: 3, positions: 0..<0)
		shrunk.reply = ["playlist: 3\nstate: stop\nlist_OK\nACK [2@1] {playlistinfo} Bad song index\n"]
		let (client, transport) = scriptedClient([
			Self.queuePage(from: 0, version: 1, positions: 0..<2000),
			Self.queuePage(from: 2000, version: 2, positions: 2000..<2001),
			Self.queuePage(from: 0, version: 2, positions: 0..<2000),
			shrunk,
			Self.queuePage(from: 0, version: 3, positions: 0..<3)
		])
		#expect(try await client.queue().map(\.queueID) == [0, 1, 2])
		#expect(transport.sent.count == 6)
	}

	/// Priorities for many entries are split into commands the server accepts, and an empty list sends nothing.
	@Test func splitsPriorityTargets() async throws {
		let first = (0..<40).map { " \"\($0)\"" }.joined()
		let (client, transport) = scriptedClient([
			.init(
				request: "command_list_ok_begin\nprioid \"5\"\(first)\nprioid \"5\" \"40\"\ncommand_list_end\n",
				reply: ["list_OK\nlist_OK\nOK\n"]
			)
		])
		try await client.setPriority(5, ids: Array(0...40))
		try await client.setPriority(5, ids: [])
		try await client.setPriority(5, positions: [])
		#expect(transport.sent.count == 2)
	}

	/// A server that cannot send chunks of the requested size keeps its default instead of failing every connection.
	@Test func toleratesRejectedBinaryLimit() async throws {
		let transport = ScriptedTransport(script: [
			.init(request: "binarylimit \"1048576\"\n", reply: ["ACK [2@0] {binarylimit} Number too large: 1048576\n"]),
			.init(request: "ping\n", reply: ["OK\n"])
		])
		let client = MPDClient(configuration: MPDClient.Configuration(endpoint: .host("test"))) { _ in transport }
		try await client.ping()
		#expect(transport.sent.last == "ping\n")
	}

	/// Tag types configured on the client are applied to every new connection.
	@Test func appliesTagTypesOnConnect() async throws {
		let transport = ScriptedTransport(script: [
			.init(request: "binarylimit \"1048576\"\n", reply: ["OK\n"]),
			.init(
				request: Self.tagTypesRequest("Artist", "Title"),
				reply: ["list_OK\nlist_OK\nlist_OK\nOK\n"]
			),
			.init(
				request: "command_list_ok_begin\nprotocol \"enable\" \"hide_playlists_in_root\"\nprotocol \"clear\"\nprotocol \"enable\" \"hide_playlists_in_root\"\ncommand_list_end\n",
				reply: ["list_OK\nlist_OK\nlist_OK\nOK\n"]
			),
			.init(request: "tagtypes \"all\"\n", reply: ["OK\n"])
		])
		let configuration = MPDClient.Configuration(
			endpoint: .host("test"),
			tagTypes: [.title, .artist],
			protocolFeatures: [.hidePlaylistsInRoot]
		)
		let client = MPDClient(configuration: configuration) { _ in transport }
		try await client.setTagTypes(nil)
		#expect(await client.session.tagTypes == nil)
	}

	/// The command list that restricts song responses to `names`.
	private static func tagTypesRequest(_ names: String...) -> String {
		let enable = "tagtypes \"enable\"" + names.map { " \"\($0)\"" }.joined() + "\n"
		return "command_list_ok_begin\n" + enable + "tagtypes \"clear\"\n" + enable + "command_list_end\n"
	}

	/// Configured tags the server does not know are left out instead of failing every connection.
	@Test func leavesOutUnknownConfiguredTagTypes() async throws {
		let transport = ScriptedTransport(script: [
			.init(request: "binarylimit \"1048576\"\n", reply: ["OK\n"]),
			.init(request: Self.tagTypesRequest("DiscSubtitle", "Title"), reply: ["ACK [2@0] {tagtypes} Unknown tag type\n"]),
			.init(request: "tagtypes\n", reply: ["tagtype: Artist\ntagtype: Title\nOK\n"]),
			.init(request: Self.tagTypesRequest("Title"), reply: ["list_OK\nlist_OK\nlist_OK\nOK\n"]),
			.init(request: "ping\n", reply: ["OK\n"])
		])
		let configuration = MPDClient.Configuration(endpoint: .host("test"), tagTypes: [.title, .discSubtitle])
		let client = MPDClient(configuration: configuration) { _ in transport }
		try await client.ping()
		#expect(transport.sent.last == "ping\n")
	}

	/// Configured protocol features the server does not know are left out instead of failing every connection.
	@Test func leavesOutUnknownConfiguredProtocolFeatures() async throws {
		let transport = ScriptedTransport(script: [
			.init(request: "binarylimit \"1048576\"\n", reply: ["OK\n"]),
			.init(
				request: "command_list_ok_begin\nprotocol \"enable\" \"future\"\nprotocol \"clear\"\nprotocol \"enable\" \"future\"\ncommand_list_end\n",
				reply: ["ACK [2@0] {protocol} Unknown protocol feature\n"]
			),
			.init(request: "protocol \"available\"\n", reply: ["feature: hide_playlists_in_root\nOK\n"]),
			.init(request: "protocol \"clear\"\n", reply: ["OK\n"]),
			.init(request: "ping\n", reply: ["OK\n"])
		])
		let configuration = MPDClient.Configuration(endpoint: .host("test"), protocolFeatures: [MPDProtocolFeature(rawValue: "future")])
		let client = MPDClient(configuration: configuration) { _ in transport }
		try await client.ping()
		#expect(transport.sent.last == "ping\n")
	}

	/// Cover art arrives in several binary chunks and is reassembled.
	@Test func reassemblesAlbumArt() async throws {
		let (client, _) = scriptedClient([
			.init(request: "albumart \"a.flac\" \"0\"\n", reply: ["size: 6\nbinary: 4\nabcd\nOK\n"]),
			.init(request: "albumart \"a.flac\" \"4\"\n", reply: ["size: 6\nbinary: 2\nef\nOK\n"])
		])
		#expect(try await client.albumArt(for: "a.flac") == Data("abcdef".utf8))
	}

	/// A comment named `binary` is text, alone or in a command list, and does not affect later binary replies.
	@Test func readsCommentNamedBinary() async throws {
		let (client, _) = scriptedClient([
			.init(request: "readcomments \"a.flac\"\n", reply: ["binary: 4\nTITLE: One\nOK\n"]),
			.init(
				request: "command_list_ok_begin\nreadcomments \"a.flac\"\nalbumart \"a.flac\" \"0\"\ncommand_list_end\n",
				reply: ["binary: yes\nlist_OK\nsize: 3\nbinary: 3\nabc\nlist_OK\nOK\n"]
			)
		])
		#expect(try await client.comments(for: "a.flac") == ["binary": "4", "TITLE": "One"])
		let responses = try await client.executeList([MPDCommand("readcomments", "a.flac"), MPDCommand("albumart", "a.flac", "0")])
		#expect(responses[0].value(for: "binary") == "yes")
		#expect(responses[1].binary == Data("abc".utf8))
	}

	/// Missing cover art is `nil`, whether the server rejects the request or answers without a picture.
	@Test func returnsNilWithoutCoverArt() async throws {
		let (client, _) = scriptedClient([
			.init(request: "albumart \"a.flac\" \"0\"\n", reply: ["ACK [50@0] {albumart} No file exists\n"]),
			.init(request: "readpicture \"a.flac\" \"0\"\n", reply: ["OK\n"])
		])
		#expect(try await client.albumArt(for: "a.flac") == nil)
		#expect(try await client.embeddedPicture(for: "a.flac") == nil)
	}

	/// An empty chunk before the announced size is an error instead of an endless loop.
	@Test func rejectsEmptyCoverArtChunk() async throws {
		let (client, _) = scriptedClient([
			.init(request: "readpicture \"a.flac\" \"0\"\n", reply: ["size: 6\ntype: image/png\nbinary: 0\n\nOK\n"])
		])
		await #expect(throws: MPDError.malformedResponse("readpicture returned an empty chunk before the end")) {
			try await client.embeddedPicture(for: "a.flac")
		}
	}

	/// Unknown tags are rejected by the first command of the list, before `clear` can disable every tag.
	@Test func rejectsUnknownTagTypesBeforeClearing() async throws {
		let (client, _) = scriptedClient([
			.init(request: Self.tagTypesRequest("DiscSubtitle", "Title"), reply: ["ACK [2@0] {tagtypes} Unknown tag type\n"])
		])
		await #expect(throws: MPDError.self) {
			try await client.setTagTypes([.title, .discSubtitle])
		}
		#expect(await client.session.tagTypes == nil)
	}

	/// The window of a stored playlist search follows the `window` keyword.
	@Test func searchesPlaylistWindow() async throws {
		let (client, _) = scriptedClient([
			.init(request: "searchplaylist \"Mix\" \"(base \\\"A\\\")\" \"window\" \"0:2\"\n", reply: ["file: A/1.flac\nOK\n"])
		])
		#expect(try await client.searchPlaylist("Mix", .base("A"), window: 0..<2).map(\.uri) == ["A/1.flac"])
	}

	/// A negative absolute time seeks to the start, since the server would read the sign as a relative seek.
	@Test func clampsNegativeSeekTimes() async throws {
		let (client, transport) = scriptedClient([
			.init(request: "seekcur \"0\"\n", reply: ["OK\n"]),
			.init(request: "seekcur \"-1.5\"\n", reply: ["OK\n"])
		])
		try await client.seek(to: -1.5)
		try await client.seek(by: -1.5)
		#expect(transport.sent.count == 3)
	}

	/// Playlist loading, saving and range commands use the documented argument order.
	@Test func sendsPlaylistCommands() async throws {
		let (client, _) = scriptedClient([
			.init(request: "load \"Mix\" \"0:\" \"+0\"\n", reply: ["OK\n"]),
			.init(request: "load \"Mix\" \"2:5\"\n", reply: ["OK\n"]),
			.init(request: "save \"Mix\" \"append\"\n", reply: ["OK\n"]),
			.init(request: "playlistadd \"Mix\" \"a.flac\" \"0\"\n", reply: ["OK\n"]),
			.init(request: "playlistmove \"Mix\" \"1:3\" \"0\"\n", reply: ["OK\n"]),
			.init(request: "playlistlength \"Mix\"\n", reply: ["songs: 3\nplaytime: 600\nOK\n"]),
			.init(request: "listplaylist \"Mix\"\n", reply: ["file: a.flac\nfile: b.flac\nOK\n"])
		])
		try await client.loadPlaylist("Mix", at: .afterCurrent(0))
		try await client.loadPlaylist("Mix", range: 2..<5)
		try await client.saveQueue(as: "Mix", mode: .append)
		try await client.addToPlaylist("Mix", uri: "a.flac", at: 0)
		try await client.moveInPlaylist("Mix", positions: 1..<3, to: 0)
		let length = try await client.playlistLength("Mix")
		#expect(length.songs == 3 && length.duration == 600)
		#expect(try await client.playlistURIs("Mix") == ["a.flac", "b.flac"])
	}

	/// Queue queries and edits use the documented argument order.
	@Test func sendsQueueCommands() async throws {
		let (client, _) = scriptedClient([
			.init(request: "playlistsearch \"(Artist contains \\\"x\\\")\" \"window\" \"0:5\"\n", reply: ["file: a.flac\nOK\n"]),
			.init(request: "plchangesposid \"7\"\n", reply: ["cpos: 0\nId: 4\ncpos: 1\nId: 9\nOK\n"]),
			.init(request: "prio \"255\" \"0:2\" \"5:6\"\n", reply: ["OK\n"]),
			.init(request: "rangeid \"4\" \"10:\"\n", reply: ["OK\n"]),
			.init(request: "rangeid \"4\" \":\"\n", reply: ["OK\n"]),
			.init(request: "seekid \"4\" \"1.5\"\n", reply: ["OK\n"]),
			.init(request: "mixrampdelay \"nan\"\n", reply: ["OK\n"])
		])
		#expect(try await client.queueSearch(.tag(.artist, .contains, "x"), window: 0..<5).count == 1)
		#expect(try await client.queuePositionChanges(since: 7) == [MPDQueueChange(position: 0, id: 4), MPDQueueChange(position: 1, id: 9)])
		try await client.setPriority(999, positions: [0..<2, 5..<6])
		try await client.setPlaybackRange(id: 4, start: 10, end: nil)
		try await client.setPlaybackRange(id: 4, start: nil, end: nil)
		try await client.seek(id: 4, to: 1.5)
		try await client.setMixRampDelay(nil)
	}

	/// Database queries with groups and positions use the documented argument order.
	@Test func sendsDatabaseCommands() async throws {
		let (client, _) = scriptedClient([
			.init(
				request: "list \"Album\" \"group\" \"AlbumArtist\"\n",
				reply: ["AlbumArtist: A\nAlbum: One\nAlbum: Two\nAlbumArtist: B\nAlbum: Three\nOK\n"]
			),
			.init(request: "count \"group\" \"Genre\"\n", reply: ["Genre: Jazz\nsongs: 2\nplaytime: 300\nGenre: Rock\nsongs: 1\nplaytime: 200\nOK\n"]),
			.init(request: "findadd \"(Album == \\\"One\\\")\" \"position\" \"+0\"\n", reply: ["OK\n"]),
			.init(request: "listfiles \"\"\n", reply: ["directory: album\nLast-Modified: 2024-01-01T00:00:00Z\nfile: cover.jpg\nsize: 1234\nOK\n"])
		])
		let albums = try await client.list(.album, groupedBy: [.albumArtist])
		#expect(albums == [
			MPDTagGroup(group: [.albumArtist: "A"], values: ["One", "Two"]),
			MPDTagGroup(group: [.albumArtist: "B"], values: ["Three"])
		])
		let genres = try await client.count(groupedBy: .genre)
		#expect(genres == [MPDCountGroup(value: "Jazz", songs: 2, duration: 300), MPDCountGroup(value: "Rock", songs: 1, duration: 200)])
		try await client.findAdd(.tag(.album, .equal, "One"), at: .afterCurrent(0))
		let files = try await client.listFiles()
		#expect(files.map(\.id) == ["directory:album", "file:cover.jpg"])
		#expect(files[1].size == 1234)
	}

	/// Decoder plugins collect their suffixes and MIME types.
	@Test func parsesDecoders() async throws {
		let (client, _) = scriptedClient([
			.init(request: "decoders\n", reply: ["plugin: flac\nsuffix: flac\nmime_type: audio/flac\nplugin: pcm\nOK\n"])
		])
		#expect(try await client.decoders() == [
			MPDDecoderPlugin(name: "flac", suffixes: ["flac"], mimeTypes: ["audio/flac"]),
			MPDDecoderPlugin(name: "pcm")
		])
	}
}

/// A command with an optional argument, and the first server version that accepts it.
struct VersionedCommand: Sendable, CustomTestStringConvertible {
	/// The line the client sends.
	let request: String

	/// The first protocol version that accepts the argument.
	let minimum: MPDVersion

	/// The protocol version released just before `minimum`.
	let previous: MPDVersion

	/// The server's reply to `request`.
	var reply = "OK\n"

	/// Calls the client method under test.
	let run: @Sendable (MPDClient) async throws -> Void

	/// Names the test case after the request.
	var testDescription: String {
		request.trimmingCharacters(in: .newlines)
	}

	/// Commands whose positions, sort, window or range need more than MPD 0.21.
	static let all: [VersionedCommand] = [
		.init(request: "add \"a\" \"3\"\n", minimum: MPDVersion(0, 23, 3), previous: MPDVersion(0, 23, 1)) {
			try await $0.add("a", at: 3)
		},
		.init(request: "add \"a\" \"+0\"\n", minimum: MPDVersion(0, 23, 3), previous: MPDVersion(0, 23, 1)) {
			try await $0.add("a", at: .afterCurrent(0))
		},
		.init(
			request: "command_list_ok_begin\nadd \"b\" \"3\"\nadd \"a\" \"3\"\ncommand_list_end\n",
			minimum: MPDVersion(0, 23, 3),
			previous: MPDVersion(0, 23, 1),
			reply: "list_OK\nlist_OK\nOK\n"
		) {
			try await $0.add(["a", "b"], at: 3)
		},
		.init(request: "addid \"a\" \"+0\"\n", minimum: MPDVersion(0, 23), previous: MPDVersion(0, 22, 4), reply: "Id: 7\nOK\n") {
			try await $0.addSong("a", at: .afterCurrent(0))
		},
		.init(request: "playlistadd \"Mix\" \"a\" \"0\"\n", minimum: MPDVersion(0, 23, 3), previous: MPDVersion(0, 23, 1)) {
			try await $0.addToPlaylist("Mix", uri: "a", at: 0)
		},
		.init(request: "load \"Mix\" \"0:\" \"+0\"\n", minimum: MPDVersion(0, 23, 1), previous: MPDVersion(0, 23)) {
			try await $0.loadPlaylist("Mix", at: .afterCurrent(0))
		},
		.init(request: "findadd \"(Album == \\\"One\\\")\" \"position\" \"3\"\n", minimum: MPDVersion(0, 23), previous: MPDVersion(0, 22, 4)) {
			try await $0.findAdd(.tag(.album, .equal, "One"), at: 3)
		},
		.init(request: "findadd \"(Album == \\\"One\\\")\" \"position\" \"+0\"\n", minimum: MPDVersion(0, 23, 5), previous: MPDVersion(0, 23, 4)) {
			try await $0.findAdd(.tag(.album, .equal, "One"), at: .afterCurrent(0))
		},
		.init(request: "searchadd \"(Album == \\\"One\\\")\" \"position\" \"-0\"\n", minimum: MPDVersion(0, 23, 5), previous: MPDVersion(0, 23, 4)) {
			try await $0.searchAdd(.tag(.album, .equal, "One"), at: .beforeCurrent(0))
		},
		.init(
			request: "searchaddpl \"Mix\" \"(Album == \\\"One\\\")\" \"position\" \"0\"\n",
			minimum: MPDVersion(0, 23, 4),
			previous: MPDVersion(0, 23, 3)
		) {
			try await $0.searchAddToPlaylist("Mix", .tag(.album, .equal, "One"), at: 0)
		},
		.init(
			request: "findadd \"(Album == \\\"One\\\")\" \"sort\" \"Title\"\n",
			minimum: MPDVersion(0, 22),
			previous: MPDVersion(0, 21)
		) {
			try await $0.findAdd(.tag(.album, .equal, "One"), sort: MPDSort(.title))
		},
		.init(
			request: "findadd \"(Album == \\\"One\\\")\" \"window\" \"0:5\"\n",
			minimum: MPDVersion(0, 22),
			previous: MPDVersion(0, 21)
		) {
			try await $0.findAdd(.tag(.album, .equal, "One"), window: 0..<5)
		},
		.init(
			request: "searchadd \"(Album == \\\"One\\\")\" \"sort\" \"Title\"\n",
			minimum: MPDVersion(0, 22),
			previous: MPDVersion(0, 21)
		) {
			try await $0.searchAdd(.tag(.album, .equal, "One"), sort: MPDSort(.title))
		},
		.init(
			request: "searchadd \"(Album == \\\"One\\\")\" \"window\" \"0:5\"\n",
			minimum: MPDVersion(0, 22),
			previous: MPDVersion(0, 21)
		) {
			try await $0.searchAdd(.tag(.album, .equal, "One"), window: 0..<5)
		},
		.init(
			request: "searchaddpl \"Mix\" \"(Album == \\\"One\\\")\" \"sort\" \"Title\"\n",
			minimum: MPDVersion(0, 22),
			previous: MPDVersion(0, 21)
		) {
			try await $0.searchAddToPlaylist("Mix", .tag(.album, .equal, "One"), sort: MPDSort(.title))
		},
		.init(
			request: "searchaddpl \"Mix\" \"(Album == \\\"One\\\")\" \"window\" \"0:5\"\n",
			minimum: MPDVersion(0, 22),
			previous: MPDVersion(0, 21)
		) {
			try await $0.searchAddToPlaylist("Mix", .tag(.album, .equal, "One"), window: 0..<5)
		},
		.init(
			request: "listplaylist \"Mix\" \"1:3\"\n",
			minimum: MPDVersion(0, 24),
			previous: MPDVersion(0, 23, 5)
		) {
			_ = try await $0.playlistURIs("Mix", range: 1..<3)
		},
		.init(request: "consume \"oneshot\"\n", minimum: MPDVersion(0, 24), previous: MPDVersion(0, 23, 5)) {
			try await $0.setConsume(.oneshot)
		},
		.init(request: "find \"(base \\\"\\\")\" \"sort\" \"-Added\"\n", minimum: MPDVersion(0, 24), previous: MPDVersion(0, 23, 5)) {
			_ = try await $0.find(.and([]), sort: .added(descending: true))
		},
		.init(request: "delpartition \"zone\"\n", minimum: MPDVersion(0, 22), previous: MPDVersion(0, 21)) {
			try await $0.deletePartition("zone")
		},
		.init(request: "moveoutput \"Speakers\"\n", minimum: MPDVersion(0, 22), previous: MPDVersion(0, 21)) {
			try await $0.moveOutputToCurrentPartition("Speakers")
		}
	]
}
