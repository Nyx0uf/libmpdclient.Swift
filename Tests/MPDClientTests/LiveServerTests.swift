import Foundation
@testable import MPDClient
import Testing

/// Tests against a real server, run only when `MPD_TEST_HOST` is set (and optionally `MPD_TEST_PORT`).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MPD_TEST_HOST"] != nil))
struct LiveServerTests {
	/// A client for the server named by the environment.
	private let client: MPDClient = {
		let environment = ProcessInfo.processInfo.environment
		let port = environment["MPD_TEST_PORT"].flatMap { UInt16($0) } ?? 6600
		return MPDClient(host: environment["MPD_TEST_HOST"] ?? "localhost", port: port)
	}()

	/// Status, stats, outputs and the root directory can be read.
	@Test func readsServerState() async throws {
		let version = try await client.serverVersion
		#expect(version >= MPDVersion(0, 21))
		let status = try await client.status()
		#expect(status.queueLength >= 0)
		_ = try await client.stats()
		_ = try await client.outputs()
		_ = try await client.listDirectory()
		await client.disconnect()
	}

	/// Changing an option is reported through the event stream.
	@Test func reportsOptionChanges() async throws {
		let events = client.events(for: [.options])
		let original = try await client.status().isRepeating
		let watcher = Task {
			for try await changed in events {
				return changed
			}
			return []
		}
		// Give the idle connection time to start waiting before changing the option.
		try await Task.sleep(for: .milliseconds(300))
		try await client.setRepeat(!original)
		let changed = try await watcher.value
		try await client.setRepeat(original)
		#expect(changed.contains(.options))
		await client.disconnect()
	}

	/// Server errors surface as typed acknowledgements.
	@Test func reportsServerErrors() async throws {
		await #expect {
			try await client.play(id: 999_999)
		} throws: { error in
			guard case let MPDError.server(ack) = error else {
				return false
			}

			return ack.code == .noExist || ack.code == .argument
		}
		await client.disconnect()
	}

	/// Partitions can be created, selected, kept across reconnections and deleted.
	@Test func managesPartitions() async throws {
		let name = "mpdclient-test-\(UInt32.random(in: 0...UInt32.max))"
		try await client.createPartition(name)
		#expect(try await client.partitions().contains(name))
		try await client.switchPartition(to: name)
		#expect(try await client.status().partition == name)
		await client.disconnect()
		#expect(try await client.status().partition == name)
		try await client.switchPartition(to: "default")
		try await client.deletePartition(name)
		#expect(try await !client.partitions().contains(name))
		await client.disconnect()
	}

	/// The root mount is always listed.
	@Test func listsMounts() async throws {
		let mounts = try await client.mounts()
		#expect(mounts.contains { $0.path.isEmpty })
		await client.disconnect()
	}

	/// Stickers on a song can be set, counted, listed, found and deleted.
	///
	/// Needs `MPD_TEST_STICKER_URI`, a song in the database of a server with a `sticker_file`.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["MPD_TEST_STICKER_URI"] != nil))
	func managesStickers() async throws {
		let uri = try #require(ProcessInfo.processInfo.environment["MPD_TEST_STICKER_URI"])
		try await client.deleteSticker(uri: uri)
		#expect(try await client.sticker("rating", uri: uri) == nil)
		try await client.setSticker("rating", to: "3", uri: uri)
		try await client.incrementSticker("rating", by: 2, uri: uri)
		try await client.setSticker("note", to: "a=b", uri: uri)
		#expect(try await client.stickers(uri: uri) == ["rating": "5", "note": "a=b"])
		let matches = try await client.findStickers("rating", matching: (.greaterThanInteger, "4"))
		#expect(matches == [MPDStickerMatch(uri: uri, value: "5")])
		#expect(try await client.stickerNames().contains("rating"))
		try await client.deleteSticker(uri: uri)
		#expect(try await client.stickers(uri: uri).isEmpty)
		await client.disconnect()
	}

	/// A local directory can be mounted and unmounted.
	///
	/// Needs `MPD_TEST_MOUNT_URI`, a network storage URI such as `nfs://server/music` that the server can reach,
	/// and a server using the `simple` database with a `cache_directory`.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["MPD_TEST_MOUNT_URI"] != nil))
	func mountsStorage() async throws {
		let uri = try #require(ProcessInfo.processInfo.environment["MPD_TEST_MOUNT_URI"])
		try await client.mount(uri, at: "mpdclient-test")
		#expect(try await client.mounts().contains { $0.path == "mpdclient-test" })
		try await client.unmount("mpdclient-test")
		#expect(try await !client.mounts().contains { $0.path == "mpdclient-test" })
		await client.disconnect()
	}

	/// A message sent to a channel reaches the subscribed stream.
	@Test func deliversMessages() async throws {
		let channel = "mpdclient-test-\(UInt32.random(in: 0...UInt32.max))"
		let messages = client.messages(on: [channel])
		let reader = Task { () -> MPDMessage? in
			for try await message in messages {
				return message
			}
			return nil
		}
		// Wait until the stream's connection has subscribed before sending.
		var attempts = 0
		while try await !client.channels().contains(channel), attempts < 50 {
			attempts += 1
			try await Task.sleep(for: .milliseconds(20))
		}
		try await client.sendMessage("hello", to: channel)
		#expect(try await reader.value == MPDMessage(channel: channel, text: "hello"))
		await client.disconnect()
	}

	/// A song's Chromaprint fingerprint can be read.
	///
	/// Needs `MPD_TEST_FINGERPRINT_URI`, a song in the database of a server built with Chromaprint.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["MPD_TEST_FINGERPRINT_URI"] != nil))
	func readsFingerprint() async throws {
		let uri = try #require(ProcessInfo.processInfo.environment["MPD_TEST_FINGERPRINT_URI"])
		#expect(try await !client.fingerprint(for: uri).isEmpty)
		await client.disconnect()
	}

	/// Connection settings, reflection and tag types work, and tag types survive a reconnection.
	@Test func negotiatesConnectionSettings() async throws {
		try await client.ping()
		#expect(try await client.commands().contains("status"))
		_ = try await client.unavailableCommands()
		_ = try await client.urlHandlers()
		#expect(try await !client.decoders().isEmpty)
		try await client.setTagTypes([.title, .artist])
		await client.disconnect()
		#expect(try await Set(client.tagTypes()) == [.title, .artist])
		try await client.setTagTypes(nil)
		#expect(try await client.tagTypes().count > 2)
		if try await client.supports(MPDVersion(0, 24)) {
			#expect(try await client.availableTagTypes().contains(.album))
			let available = try await client.availableProtocolFeatures()
			try await client.setProtocolFeatures(Set(available))
			#expect(try await Set(client.protocolFeatures()) == Set(available))
			try await client.setProtocolFeatures([])
		}
		await client.disconnect()
	}

	/// A command after the server's idle timeout succeeds by reconnecting.
	///
	/// Needs `MPD_TEST_IDLE_TIMEOUT`, the server's `connection_timeout` in seconds.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["MPD_TEST_IDLE_TIMEOUT"] != nil))
	func reconnectsAfterIdleTimeout() async throws {
		let timeout = try #require(ProcessInfo.processInfo.environment["MPD_TEST_IDLE_TIMEOUT"].flatMap { Int($0) })
		let client = MPDClient(configuration: client.configuration)
		let first = try await client.connect()
		try await Task.sleep(for: .seconds(timeout + 2))
		_ = try await client.status()
		#expect(try await client.connect() !== first)
		await client.disconnect()
	}

	/// The server answers over a Unix socket, including `config`, which it reserves for local clients.
	///
	/// Needs `MPD_TEST_SOCKET`, the path of the server's Unix socket.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["MPD_TEST_SOCKET"] != nil))
	func connectsOverUnixSocket() async throws {
		let path = try #require(ProcessInfo.processInfo.environment["MPD_TEST_SOCKET"])
		let client = MPDClient(configuration: MPDClient.Configuration(endpoint: .unixSocket(path: path)))
		_ = try await client.status()
		#expect(try await client.serverConfiguration()["music_directory"] != nil)
		await client.disconnect()
	}

	/// The server is reachable through a Bonjour service name.
	///
	/// Needs `MPD_TEST_SERVICE`, the name of an `_mpd._tcp` service advertised on the local network,
	/// and `MPD_TEST_SERVICE_PASSWORD` when that server requires a password.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["MPD_TEST_SERVICE"] != nil))
	func connectsThroughBonjour() async throws {
		let name = try #require(ProcessInfo.processInfo.environment["MPD_TEST_SERVICE"])
		let password = ProcessInfo.processInfo.environment["MPD_TEST_SERVICE_PASSWORD"]
		let client = MPDClient(configuration: MPDClient.Configuration(endpoint: .service(name: name), password: password))
		_ = try await client.status()
		await client.disconnect()
	}

	/// Queue, stored playlist and database commands work end to end.
	///
	/// Needs `MPD_TEST_SONG_URI`, a song in the database. The test clears the queue, so use a throwaway server.
	@Test(.enabled(if: ProcessInfo.processInfo.environment["MPD_TEST_SONG_URI"] != nil))
	func editsQueuePlaylistsAndDatabase() async throws {
		let uri = try #require(ProcessInfo.processInfo.environment["MPD_TEST_SONG_URI"])
		let name = "mpdclient-test-\(UInt32.random(in: 0...UInt32.max))"
		try await client.clearQueue()
		try await client.add([uri, uri, uri])
		let id = try await client.addSong(uri, at: 0)
		#expect(try await client.queue().map(\.queueID).first == id)
		try await client.setPriority(10, positions: [0..<2])
		try await client.setPlaybackRange(id: id, start: 0.1, end: 0.5)
		try await client.setPlaybackRange(id: id, start: nil, end: nil)
		#expect(try await client.queuePositionChanges(since: 0).count == 4)
		#expect(try await client.queueFind(.file(uri)).count == 4)
		try await client.swap(position: 0, with: 1)

		try await client.saveQueue(as: name)
		try await client.addToPlaylist(name, uri: uri, at: 0)
		#expect(try await client.playlistURIs(name).count == 5)
		try await client.removeFromPlaylist(name, positions: 0..<2)
		try await client.moveInPlaylist(name, from: 0, to: 1)
		if try await client.supports(MPDVersion(0, 24)) {
			try await client.saveQueue(as: name, mode: .append)
			#expect(try await client.playlistLength(name).songs == 7)
			try await client.moveInPlaylist(name, positions: 0..<2, to: 1)
			#expect(try await client.searchPlaylist(name, .file(uri)).count == 7)
		}
		try await client.clearQueue()
		try await client.loadPlaylist(name, range: 0..<2)
		try await client.loadPlaylist(name, range: 0..<1, at: 0)
		#expect(try await client.queue().count == 3)
		try await client.deletePlaylist(name)

		try await client.clearQueue()
		try await client.findAdd(.file(uri), at: 0)
		try await client.searchAddToPlaylist(name, .file(uri))
		#expect(try await client.playlistURIs(name) == [uri])
		try await client.deletePlaylist(name)
		try await client.clearQueue()

		let directory = uri.split(separator: "/").dropLast().joined(separator: "/")
		#expect(try await client.listFiles(directory).contains { !$0.isDirectory })
		#expect(try await client.listAll().contains { $0.id == "file:" + uri })
		#expect(try await client.listAllInfo(directory).contains { $0.id == "file:" + uri })
		_ = try await client.comments(for: uri)
		_ = try await client.list(.album, groupedBy: [.albumArtist])
		#expect(try await client.count(groupedBy: .genre).reduce(0) { $0 + $1.songs } >= 1)
		try await client.setMixRampThreshold(0)
		try await client.setMixRampDelay(nil)
		await client.disconnect()
	}
}
