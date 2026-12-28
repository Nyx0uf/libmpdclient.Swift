import Foundation

/// One open protocol session with an MPD server.
///
/// The server answers commands strictly in order, so the connection runs one
/// command or command list at a time; concurrent callers wait their turn in FIFO order.
/// A transport or protocol failure closes the connection, while a server `ACK`
/// leaves it usable.
public actor MPDConnection {
	/// The protocol version from the server greeting.
	public nonisolated let serverVersion: MPDVersion

	/// The byte stream to the server.
	private let transport: any MPDTransport

	/// Bytes received but not yet consumed.
	private var parser: MPDResponseParser

	/// Whether a command currently owns the connection.
	private var isBusy = false

	/// Callers waiting for the connection, resumed in arrival order.
	private var waiters: [CheckedContinuation<Void, Never>] = []

	/// The number of requests waiting for the connection.
	var waitingCount: Int {
		waiters.count
	}

	/// Whether the connection has been closed and can no longer be used.
	public private(set) var isClosed = false

	/// Whether the server closed or reset the connection before the last request was written,
	/// or before sending any byte of its reply.
	///
	/// MPD closes idle client connections after its `connection_timeout`, without reading
	/// pending input. When this is `true`, the server did not run the last request,
	/// so it is safe to send it again on a new connection.
	///
	/// This assumes MPD answers every request it runs before closing. A server that runs a
	/// request and then exits without replying looks the same; with MPD, only `kill` does
	/// that, and the replacement connection then fails because the server is gone.
	private(set) var closedByServerBeforeReply = false

	/// Whether cancelling the caller of one request closed the connection.
	///
	/// Only that caller, which gets a `CancellationError`, had sent anything. Every other request that
	/// fails with `MPDError.connectionClosed` was still waiting its turn, so it is safe to send on a new connection.
	private(set) var closedByCancellation = false

	/// Bytes of the current exchange's reply received so far.
	private var replyByteCount = 0

	/// Creates a connection after the greeting has been read.
	private init(transport: any MPDTransport, parser: MPDResponseParser, serverVersion: MPDVersion) {
		self.transport = transport
		self.parser = parser
		self.serverVersion = serverVersion
	}

	/// Connects to a server over the network and reads its greeting, both within `timeout`.
	public static func connect(to endpoint: MPDEndpoint, timeout: Duration = .seconds(10)) async throws -> MPDConnection {
		let deadline = ContinuousClock.now + timeout
		let transport = try await NetworkTransport.connect(to: endpoint, timeout: timeout)
		return try await transport.withDeadline(deadline) {
			try await open(transport: transport)
		}
	}

	/// Reads the greeting from an already connected transport.
	///
	/// The transport is closed if the greeting is missing or invalid.
	public static func open(transport: any MPDTransport) async throws -> MPDConnection {
		var parser = MPDResponseParser()
		do {
			while true {
				if let line = parser.nextLine() {
					let prefix = "OK MPD "
					guard line.hasPrefix(prefix), let version = MPDVersion(line.dropFirst(prefix.count)) else {
						throw MPDError.invalidGreeting(line)
					}

					return MPDConnection(transport: transport, parser: parser, serverVersion: version)
				}
				let chunk = try await transport.receive()
				guard !chunk.isEmpty else {
					throw MPDError.connectionClosed
				}

				parser.append(chunk)
			}
		} catch {
			transport.close()
			throw error
		}
	}

	/// Sends one command and returns its response.
	///
	/// - Throws: `MPDError.server` when the server rejects the command, another
	///   `MPDError` when the connection fails, or `CancellationError`.
	public func execute(_ command: MPDCommand) async throws -> MPDResponse {
		let line = try command.encoded()
		return try await exclusively {
			try await send(Data(line.utf8))
			let (response, terminator) = try await readResponse()
			guard terminator == .ok else {
				throw MPDError.malformedResponse("Unexpected list_OK outside a command list")
			}

			return response
		}
	}

	/// Sends commands as one command list and returns one response per command.
	///
	/// The server stops at the first failing command; its `ACK` reports that command's index.
	public func executeList(_ commands: [MPDCommand]) async throws -> [MPDResponse] {
		if commands.count < 2 {
			return try await commands.asyncMap { try await execute($0) }
		}
		var text = "command_list_ok_begin\n"
		for command in commands {
			text += try command.encoded()
		}
		text += "command_list_end\n"
		return try await exclusively {
			try await send(Data(text.utf8))
			var responses: [MPDResponse] = []
			responses.reserveCapacity(commands.count)
			for _ in commands {
				let (response, terminator) = try await readResponse()
				guard terminator == .listOK else {
					throw MPDError.malformedResponse("Command list ended after \(responses.count) of \(commands.count) responses")
				}

				responses.append(response)
			}
			let (trailing, terminator) = try await readResponse()
			guard terminator == .ok, trailing.pairs.isEmpty else {
				throw MPDError.malformedResponse("Command list is missing its final OK")
			}

			return responses
		}
	}

	/// Closes the connection; commands in flight fail with `MPDError.connectionClosed`.
	public func close() {
		guard !isClosed else {
			return
		}

		isClosed = true
		transport.close()
	}

	/// How a successful response ended.
	private enum Terminator {
		/// A plain `OK`.
		case ok

		/// A `list_OK` inside a command list.
		case listOK
	}

	/// Reads pairs and binary data until the response terminator.
	private func readResponse() async throws -> (MPDResponse, Terminator) {
		var response = MPDResponse()
		while true {
			while let event = try parser.next() {
				switch event {
					case let .pair(pair):
						response.pairs.append(pair)

					case let .binary(data):
						response.binary = data

					case .ok:
						return (response, .ok)

					case .listOK:
						return (response, .listOK)

					case let .ack(ack):
						throw MPDError.server(ack)
				}
			}
			let chunk = try await transport.receive()
			guard !chunk.isEmpty else {
				if !isClosed, replyByteCount == 0, !parser.hasBufferedBytes {
					closedByServerBeforeReply = true
				}
				throw MPDError.connectionClosed
			}

			replyByteCount += chunk.count
			parser.append(chunk)
		}
	}

	/// Runs a request/response exchange while holding the connection.
	///
	/// Any failure other than a server `ACK` closes the connection, because the
	/// remaining bytes of a partial response would corrupt the next exchange.
	private func exclusively<Result: Sendable>(_ body: () async throws -> Result) async throws -> Result {
		await acquire()
		defer {
			release()
		}
		guard !isClosed else {
			throw MPDError.connectionClosed
		}

		try Task.checkCancellation()
		replyByteCount = 0
		do {
			return try await body()
		} catch {
			if case MPDError.server = error {
				throw error
			}
			let wasClosed = isClosed
			close()
			if Task.isCancelled {
				if !wasClosed {
					closedByCancellation = true
					// The transport ended because of the cancellation, not because of the server.
					closedByServerBeforeReply = false
				}
				throw CancellationError()
			}
			throw wasClosed ? MPDError.connectionClosed : error
		}
	}

	/// Writes a request, noting when the server had already closed the connection, since it then never read the request.
	private func send(_ data: Data) async throws {
		do {
			try await transport.send(data)
		} catch MPDError.connectionClosed {
			if !isClosed {
				closedByServerBeforeReply = true
			}
			throw MPDError.connectionClosed
		}
	}

	/// Waits until no other exchange owns the connection, then takes it.
	private func acquire() async {
		guard isBusy else {
			isBusy = true
			return
		}

		await withCheckedContinuation { waiters.append($0) }
	}

	/// Hands the connection to the next waiter, or marks it idle.
	private func release() {
		if waiters.isEmpty {
			isBusy = false
		} else {
			waiters.removeFirst().resume()
		}
	}
}

/// Sequential asynchronous helpers.
extension Array {
	/// Maps the elements in order with an asynchronous transform.
	func asyncMap<T>(_ transform: (Element) async throws -> T) async rethrows -> [T] {
		var results: [T] = []
		results.reserveCapacity(count)
		for element in self {
			try await results.append(transform(element))
		}
		return results
	}
}
