import Foundation
@testable import MPDClient
import Network
import Synchronization
import Testing

/// Tests for timeouts, cancellation and the end of connections.
@Suite(.timeLimit(.minutes(1)))
struct ConnectionLifecycleTests {
	/// The setup step of every connection to a scripted server.
	private static let setup = ScriptedTransport.Step(request: "binarylimit \"1048576\"\n", reply: ["OK\n"])

	/// A cover art request whose reply stops in the middle of the payload.
	private static let stalledArt = ScriptedTransport.Step(
		request: "albumart \"a.flac\" \"0\"\n",
		reply: ["size: 100\nbinary: 100\nabc"]
	)

	/// Creates a client that connects to `transports` in order.
	private func client(_ transports: TransportQueue, timeout: Duration = .seconds(10)) -> MPDClient {
		MPDClient(configuration: MPDClient.Configuration(endpoint: .host("test"), connectionTimeout: timeout)) { _ in
			try transports.next()
		}
	}

	/// Waits until the last request sent on `transport` is `request`.
	private func waitForRequest(_ request: String, on transport: ScriptedTransport) async {
		while transport.sent.last != request {
			await Task.yield()
		}
	}

	/// The connection timeout covers a server that accepts the connection but never greets.
	@Test func timesOutWithoutGreeting() async {
		let transport = ScriptedTransport(greeting: "")
		await #expect(throws: MPDError.timedOut) {
			try await client(TransportQueue([transport]), timeout: .milliseconds(50)).ping()
		}
		#expect(transport.isClosed)
	}

	/// The connection timeout covers a server that greets but never answers the setup commands.
	@Test func timesOutDuringSetup() async {
		let transport = ScriptedTransport(script: [.init(request: Self.setup.request, reply: [])])
		await #expect(throws: MPDError.timedOut) {
			try await client(TransportQueue([transport]), timeout: .milliseconds(50)).ping()
		}
		#expect(transport.isClosed)
	}

	/// Cancelling a request in the middle of its reply does not fail the commands waiting behind it.
	@Test func cancellationSparesWaitingCommands() async throws {
		let first = ScriptedTransport(script: [Self.setup, Self.stalledArt])
		let next = ScriptedTransport.Step(request: "next\n", reply: ["OK\n"])
		let second = ScriptedTransport(script: [Self.setup, next, next])
		let client = client(TransportQueue([first, second]))
		let art = Task {
			try await client.albumArt(for: "a.flac")
		}
		await waitForRequest(Self.stalledArt.request, on: first)
		let connection = try await client.connect()
		let waiting = (0..<2).map { _ in
			Task {
				try await client.next()
			}
		}
		while await connection.waitingCount < 2 {
			await Task.yield()
		}
		art.cancel()
		await #expect(throws: CancellationError.self) {
			try await art.value
		}
		for task in waiting {
			try await task.value
		}
		#expect(second.sent == [Self.setup.request, next.request, next.request])
	}

	/// A command waiting when `disconnect()` closes the connection fails instead of reconnecting.
	@Test func disconnectFailsWaitingCommands() async throws {
		let first = ScriptedTransport(script: [Self.setup, Self.stalledArt])
		let transports = TransportQueue([first, ScriptedTransport(script: [Self.setup])])
		let client = client(transports)
		let art = Task {
			try await client.albumArt(for: "a.flac")
		}
		await waitForRequest(Self.stalledArt.request, on: first)
		let connection = try await client.connect()
		let waiting = Task {
			try await client.next()
		}
		while await connection.waitingCount < 1 {
			await Task.yield()
		}
		await client.disconnect()
		await #expect(throws: MPDError.connectionClosed) {
			try await waiting.value
		}
		await #expect(throws: MPDError.connectionClosed) {
			try await art.value
		}
		#expect(transports.remaining == 1)
	}

	/// `disconnect()` also fails a caller that joined another caller's connection attempt, whose connection it never uses.
	@Test func disconnectFailsJoinedAttempt() async throws {
		let transport = ScriptedTransport(script: [Self.setup, .init(request: "next\n", reply: ["OK\n"])])
		let gate = Gate()
		let isOpening = Gate()
		let client = MPDClient(configuration: MPDClient.Configuration(endpoint: .host("test"))) { _ in
			isOpening.open()
			await gate.wait()
			return transport
		}
		let first = Task {
			try await client.connect()
		}
		await isOpening.wait()
		let joined = Task {
			try await client.next()
		}
		try await Task.sleep(for: .milliseconds(20))
		await client.disconnect()
		gate.open()
		await #expect(throws: (any Error).self) {
			try await first.value
		}
		await #expect(throws: (any Error).self) {
			try await joined.value
		}
		#expect(!transport.sent.contains("next\n"))
	}

	/// `killServer()` replaces a connection the server closed while idle, instead of taking it for a successful `kill`.
	@Test func killsServerAfterIdleTimeout() async throws {
		let first = ScriptedTransport(script: [Self.setup])
		let second = ScriptedTransport(script: [
			Self.setup,
			.init(request: "ping\n", reply: ["OK\n"]),
			.init(request: "kill\n", reply: [], closesConnection: true)
		])
		let client = client(TransportQueue([first, second]))
		try await client.connect()
		first.close()
		try await client.killServer()
		#expect(second.sent.last == "kill\n")
	}

	/// Dropping a client without `disconnect()` closes its connection.
	@Test func droppingClientClosesConnection() async throws {
		let server = try await LoopbackServer()
		func useClient() async throws {
			let endpoint = MPDEndpoint.host("127.0.0.1", port: server.port)
			try await MPDClient(configuration: MPDClient.Configuration(endpoint: endpoint, binaryChunkSize: nil)).connect()
		}
		try await useClient()
		await server.waitForClose()
		server.stop()
	}
}

/// A TCP server on the loopback interface that greets one client like MPD and notices when it disconnects.
private final class LoopbackServer: Sendable {
	/// The listening socket.
	private let listener: NWListener

	/// Opens when the client closes its connection.
	private let closed = Gate()

	/// The port the server listens on.
	let port: UInt16

	/// Starts listening on a free port.
	init() async throws {
		let parameters = NWParameters.tcp
		parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
		let listener = try NWListener(using: parameters)
		let ready = Gate()
		let closed = closed
		listener.stateUpdateHandler = { state in
			switch state {
				case .ready, .failed, .cancelled:
					ready.open()

				default:
					break
			}
		}
		listener.newConnectionHandler = { connection in
			connection.start(queue: .global())
			connection.send(content: Data("OK MPD 0.24.0\n".utf8), completion: .idempotent)
			connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in
				connection.cancel()
				closed.open()
			}
		}
		listener.start(queue: .global())
		await ready.wait()
		self.listener = listener
		port = try #require(listener.port?.rawValue)
	}

	/// Suspends until the client disconnects.
	func waitForClose() async {
		await closed.wait()
	}

	/// Stops listening.
	func stop() {
		listener.cancel()
	}
}
