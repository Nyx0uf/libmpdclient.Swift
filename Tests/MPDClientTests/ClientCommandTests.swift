import Foundation
@testable import MPDClient
import Synchronization
import Testing

/// Tests that `MPDClient` sends the expected commands, against a scripted server.
struct ClientCommandTests {
	/// Creates a client whose single connection follows `script`.
	private func client(
		_ script: [ScriptedTransport.Step],
		partition: String? = nil,
		greeting: String = "OK MPD 0.24.0\n"
	) -> (MPDClient, ScriptedTransport) {
		let transport = ScriptedTransport(greeting: greeting, script: [.init(request: "binarylimit \"1048576\"\n", reply: ["OK\n"])] + script)
		let configuration = MPDClient.Configuration(endpoint: .host("test"), partition: partition)
		return (MPDClient(configuration: configuration) { _ in transport }, transport)
	}

	/// Sticker commands quote their arguments and parse values.
	@Test func sendsStickerCommands() async throws {
		let (client, transport) = client([
			.init(request: "sticker \"get\" \"song\" \"a b.flac\" \"rating\"\n", reply: ["sticker: rating=5\nOK\n"]),
			.init(request: "sticker \"get\" \"Album\" \"Blue\" \"rating\"\n", reply: ["ACK [50@0] {sticker} no such sticker\n"]),
			.init(request: "sticker \"dec\" \"song\" \"a b.flac\" \"plays\" \"2\"\n", reply: ["OK\n"]),
			.init(request: "sticker \"delete\" \"playlist\" \"Mix\"\n", reply: ["OK\n"]),
			.init(
				request: "sticker \"find\" \"song\" \"\" \"rating\" \"gt\" \"3\" \"sort\" \"-value_int\" \"window\" \"0:10\"\n",
				reply: ["file: a b.flac\nsticker: rating=5\nOK\n"]
			)
		])
		#expect(try await client.sticker("rating", uri: "a b.flac") == "5")
		#expect(try await client.sticker("rating", type: .tag(.album), uri: "Blue") == nil)
		try await client.incrementSticker("plays", by: -2, uri: "a b.flac")
		try await client.deleteSticker(type: .playlist, uri: "Mix")
		let matches = try await client.findStickers(
			"rating",
			matching: (.greaterThanInteger, "3"),
			sort: .integerValue(descending: true),
			window: 0..<10
		)
		#expect(matches == [MPDStickerMatch(uri: "a b.flac", value: "5")])
		#expect(transport.sent.count == 6)
	}

	/// The configured partition is selected right after connecting, and switching updates it.
	@Test func selectsPartition() async throws {
		let (client, transport) = client([
			.init(request: "partition \"zone\"\n", reply: ["OK\n"]),
			.init(request: "listpartitions\n", reply: ["partition: default\npartition: zone\nOK\n"]),
			.init(request: "partition \"default\"\n", reply: ["OK\n"])
		], partition: "zone")
		#expect(try await client.partitions() == ["default", "zone"])
		try await client.switchPartition(to: "default")
		#expect(await client.partition == "default")
		#expect(transport.sent.last == "partition \"default\"\n")
	}

	/// A failed switch keeps the previous partition.
	@Test func keepsPartitionAfterFailedSwitch() async throws {
		let (client, _) = client([
			.init(request: "partition \"nope\"\n", reply: ["ACK [50@0] {partition} partition does not exist\n"])
		])
		await #expect(throws: MPDError.self) {
			try await client.switchPartition(to: "nope")
		}
		#expect(await client.partition == nil)
	}

	/// Mount commands put the path before the URI.
	@Test func sendsMountCommands() async throws {
		let (client, _) = client([
			.init(request: "mount \"nas\" \"nfs://server/music\"\n", reply: ["OK\n"]),
			.init(request: "listmounts\n", reply: ["mount: \nstorage: /music\nmount: nas\nstorage: nfs://server/music\nOK\n"]),
			.init(request: "unmount \"nas\"\n", reply: ["OK\n"])
		])
		try await client.mount("nfs://server/music", at: "nas")
		#expect(try await client.mounts().map(\.path) == ["", "nas"])
		try await client.unmount("nas")
	}

	/// The message stream subscribes its own connection, drains pending messages, then waits for more.
	@Test func streamsMessages() async throws {
		let transport = ScriptedTransport(script: [
			.init(request: "binarylimit \"1048576\"\n", reply: ["OK\n"]),
			.init(
				request: "command_list_ok_begin\nsubscribe \"alerts\"\nsubscribe \"chat\"\ncommand_list_end\n",
				reply: ["list_OK\nlist_OK\nOK\n"]
			),
			.init(request: "readmessages\n", reply: ["channel: chat\nmessage: hello\nOK\n"]),
			.init(request: "idle \"message\"\n", reply: ["changed: message\nOK\n"]),
			.init(request: "readmessages\n", reply: ["channel: alerts\nmessage: a: b\nchannel: chat\nmessage: bye\nOK\n"]),
			.init(request: "idle \"message\"\n", reply: [])
		])
		let client = MPDClient(configuration: MPDClient.Configuration(endpoint: .host("test"))) { _ in transport }
		var received: [MPDMessage] = []
		for try await message in client.messages(on: ["chat", "alerts"]) {
			received.append(message)
			if received.count == 3 {
				break
			}
		}
		#expect(received == [
			MPDMessage(channel: "chat", text: "hello"),
			MPDMessage(channel: "alerts", text: "a: b"),
			MPDMessage(channel: "chat", text: "bye")
		])
	}

	/// Sending a message and fetching a fingerprint use the documented argument order and keys.
	@Test func sendsMessageAndReadsFingerprint() async throws {
		let (client, _) = client([
			.init(request: "sendmessage \"chat\" \"hi there\"\n", reply: ["OK\n"]),
			.init(request: "channels\n", reply: ["channel: chat\nOK\n"]),
			.init(request: "getfingerprint \"a.flac\"\n", reply: ["chromaprint: AQAAE0mUaEkSRZEGAA\nOK\n"])
		])
		try await client.sendMessage("hi there", to: "chat")
		#expect(try await client.channels() == ["chat"])
		#expect(try await client.fingerprint(for: "a.flac") == "AQAAE0mUaEkSRZEGAA")
	}

	/// A command the server never read, because it closed an idle connection, is sent again on a new connection.
	@Test func resendsAfterIdleTimeout() async throws {
		let transports = TransportQueue([
			ScriptedTransport(script: [
				.init(request: "binarylimit \"1048576\"\n", reply: ["OK\n"]),
				.init(request: "next\n", reply: [], closesConnection: true)
			]),
			ScriptedTransport(script: [
				.init(request: "binarylimit \"1048576\"\n", reply: ["OK\n"]),
				.init(request: "next\n", reply: ["OK\n"])
			])
		])
		let client = MPDClient(configuration: MPDClient.Configuration(endpoint: .host("test"))) { _ in try transports.next() }
		try await client.next()
		#expect(transports.remaining == 0)
	}

	/// A command whose reply had started is not repeated, since the server may have run it.
	@Test func doesNotResendAfterPartialReply() async throws {
		let transports = TransportQueue([
			ScriptedTransport(script: [
				.init(request: "binarylimit \"1048576\"\n", reply: ["OK\n"]),
				.init(request: "status\n", reply: ["state: play\n"], closesConnection: true)
			])
		])
		let client = MPDClient(configuration: MPDClient.Configuration(endpoint: .host("test"))) { _ in try transports.next() }
		await #expect(throws: MPDError.connectionClosed) {
			try await client.status()
		}
	}

	/// A command is sent again when writing it finds the connection already closed by the server.
	@Test func resendsWhenSendFindsConnectionClosed() async throws {
		let first = ScriptedTransport(script: [
			.init(request: "binarylimit \"1048576\"\n", reply: ["OK\n"]),
			.init(request: "ping\n", reply: ["OK\n"])
		])
		let second = ScriptedTransport(script: [
			.init(request: "binarylimit \"1048576\"\n", reply: ["OK\n"]),
			.init(request: "next\n", reply: ["OK\n"])
		])
		let transports = TransportQueue([first, second])
		let client = MPDClient(configuration: MPDClient.Configuration(endpoint: .host("test"))) { _ in try transports.next() }
		try await client.ping()
		// The server closes the idle connection; the client has not noticed yet.
		first.close()
		try await client.next()
		#expect(transports.remaining == 0)
		#expect(second.sent.last == "next\n")
	}

	/// `disconnect()` abandons a connection being opened: the attempt fails, its connection is closed,
	/// and later callers share the next attempt instead of starting another one.
	@Test func disconnectAbandonsOpeningConnection() async throws {
		let first = ScriptedTransport()
		let second = ScriptedTransport(script: [
			.init(request: "binarylimit \"1048576\"\n", reply: ["OK\n"]),
			.init(request: "ping\n", reply: ["OK\n"])
		])
		let transports = TransportQueue([first, second])
		let firstGate = Gate()
		let secondGate = Gate()
		let calls = Mutex(0)
		let client = MPDClient(configuration: MPDClient.Configuration(endpoint: .host("test"))) { _ in
			let call = calls.withLock { count in
				count += 1
				return count
			}
			await (call == 1 ? firstGate : secondGate).wait()
			return try transports.next()
		}
		let abandoned = Task {
			try await client.connect()
		}
		while calls.withLock({ $0 }) < 1 {
			await Task.yield()
		}
		await client.disconnect()
		let current = Task {
			try await client.connect()
		}
		while calls.withLock({ $0 }) < 2 {
			await Task.yield()
		}
		firstGate.open()
		await #expect(throws: (any Error).self) {
			try await abandoned.value
		}
		#expect(first.isClosed)
		let joining = Task {
			try await client.connect()
		}
		try await Task.sleep(for: .milliseconds(20))
		secondGate.open()
		let opened = try await current.value
		let joined = try await joining.value
		#expect(opened === joined)
		#expect(calls.withLock { $0 } == 2)
		try await client.ping()
		#expect(second.sent.last == "ping\n")
	}

	/// Filters that need a newer server fail before anything is sent.
	@Test func rejectsFiltersTooNewForServer() async throws {
		let (client, transport) = client([], greeting: "OK MPD 0.23.5\n")
		await #expect(throws: MPDError.self) {
			try await client.find(.tag(.artist, .startsWith, "A"))
		}
		await #expect(throws: MPDError.self) {
			try await client.count(.and([.tag(.artist, .equal, "A"), .not(.addedSince(Date(timeIntervalSince1970: 0)))]))
		}
		await #expect(throws: MPDError.self) {
			try await client.queueSearch(.anyTag(.containsIgnoringCase, "a"))
		}
		#expect(transport.sent == ["binarylimit \"1048576\"\n"])
	}
}

/// A one-shot barrier: callers of `wait()` suspend until `open()` is called, ignoring cancellation.
final class Gate: Sendable {
	/// Whether the gate is open, and the callers waiting for it.
	private let state = Mutex<(isOpen: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))

	/// Suspends until the gate opens.
	func wait() async {
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			let isOpen = state.withLock { state in
				if !state.isOpen {
					state.waiters.append(continuation)
				}
				return state.isOpen
			}
			if isOpen {
				continuation.resume()
			}
		}
	}

	/// Opens the gate and resumes every waiting caller.
	func open() {
		let waiters = state.withLock { state in
			state.isOpen = true
			defer {
				state.waiters.removeAll()
			}
			return state.waiters
		}
		for waiter in waiters {
			waiter.resume()
		}
	}
}

/// Hands out scripted transports in order, one per new connection.
final class TransportQueue: Sendable {
	/// The transports not handed out yet.
	private let transports: Mutex<[ScriptedTransport]>

	/// Creates a queue of transports.
	init(_ transports: [ScriptedTransport]) {
		self.transports = Mutex(transports)
	}

	/// The number of transports not handed out yet.
	var remaining: Int {
		transports.withLock { $0.count }
	}

	/// Returns the next transport, failing like a refused connection when none is left.
	func next() throws -> ScriptedTransport {
		try transports.withLock { transports in
			guard !transports.isEmpty else {
				throw MPDError.connectionFailed("No more scripted connections")
			}

			return transports.removeFirst()
		}
	}
}
