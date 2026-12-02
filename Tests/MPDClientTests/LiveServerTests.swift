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
}
