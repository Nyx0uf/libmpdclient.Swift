import Foundation

/// A high-level MPD client that connects on demand and reconnects after failures.
///
/// Commands share one connection. When the connection fails, the failing call
/// throws and the next call opens a new connection; commands are never retried
/// automatically, so a command with side effects runs at most once.
/// Change notifications use a separate connection, see `events(for:)`.
public actor MPDClient {
	/// How the client reaches and authenticates with the server.
	public struct Configuration: Sendable, Hashable {
		/// The server address.
		public var endpoint: MPDEndpoint

		/// The password sent after connecting, if the server requires one.
		public var password: String?

		/// How long to wait for a connection to open.
		public var connectionTimeout: Duration

		/// The binary chunk size requested with `binarylimit`, in bytes, or `nil` for the server default.
		///
		/// Larger chunks fetch cover art in fewer round trips. Requires MPD 0.22.4 or later.
		public var binaryChunkSize: Int?

		/// The partition to use after connecting, or `nil` for the server's default partition.
		public var partition: String?

		/// Creates a configuration.
		public init(
			endpoint: MPDEndpoint,
			password: String? = nil,
			connectionTimeout: Duration = .seconds(10),
			binaryChunkSize: Int? = 1 << 20,
			partition: String? = nil
		) {
			self.endpoint = endpoint
			self.password = password
			self.connectionTimeout = connectionTimeout
			self.binaryChunkSize = binaryChunkSize
			self.partition = partition
		}
	}

	/// The configuration used for every connection this client opens.
	public nonisolated let configuration: Configuration

	/// The partition every new connection switches to; starts as `configuration.partition`
	/// and follows `switchPartition(to:)`.
	public internal(set) var partition: String?

	/// The open command connection, if any.
	private var connection: MPDConnection?

	/// The connection attempt in progress, shared by concurrent callers.
	private var pendingConnection: Task<MPDConnection, any Error>?

	/// Opens the byte stream for a new connection.
	private nonisolated let makeTransport: @Sendable (Configuration) async throws -> any MPDTransport

	/// Creates a client; no connection is opened until the first command.
	public init(configuration: Configuration) {
		self.init(configuration: configuration) { configuration in
			try await NetworkTransport.connect(to: configuration.endpoint, timeout: configuration.connectionTimeout)
		}
	}

	/// Creates a client whose connections use transports from `makeTransport`, such as a scripted server in tests.
	init(configuration: Configuration, makeTransport: @escaping @Sendable (Configuration) async throws -> any MPDTransport) {
		self.configuration = configuration
		self.makeTransport = makeTransport
		partition = configuration.partition
	}

	/// Creates a client for a TCP server.
	public init(host: String, port: UInt16 = 6600, password: String? = nil) {
		self.init(configuration: Configuration(endpoint: .host(host, port: port), password: password))
	}

	/// Returns the open connection, opening and authenticating one if needed.
	@discardableResult
	public func connect() async throws -> MPDConnection {
		if let connection, await !connection.isClosed {
			return connection
		}
		connection = nil
		if let pendingConnection {
			return try await pendingConnection.value
		}
		let configuration = configuration
		let partition = partition
		let makeTransport = makeTransport
		let task = Task {
			try await Self.open(configuration, partition: partition, makeTransport: makeTransport)
		}
		pendingConnection = task
		defer {
			pendingConnection = nil
		}
		let opened = try await task.value
		connection = opened
		return opened
	}

	/// Closes the command connection. The next command reconnects.
	public func disconnect() async {
		pendingConnection?.cancel()
		pendingConnection = nil
		await connection?.close()
		connection = nil
	}

	/// The protocol version of the server, connecting if needed.
	public var serverVersion: MPDVersion {
		get async throws {
			try await connect().serverVersion
		}
	}

	/// Sends one command on the shared connection.
	@discardableResult
	public func execute(_ command: MPDCommand) async throws -> MPDResponse {
		let connection = try await connect()
		do {
			return try await connection.execute(command)
		} catch {
			await discardIfClosed(connection)
			throw error
		}
	}

	/// Sends commands as one command list on the shared connection.
	@discardableResult
	public func executeList(_ commands: [MPDCommand]) async throws -> [MPDResponse] {
		let connection = try await connect()
		do {
			return try await connection.executeList(commands)
		} catch {
			await discardIfClosed(connection)
			throw error
		}
	}

	/// Streams the subsystems that change on the server, using a dedicated connection.
	///
	/// Each element is the set of subsystems reported by one `idle` response. The
	/// stream finishes with an error when the connection fails; the caller decides
	/// whether and when to start a new stream. Cancelling the consuming task, or
	/// dropping the stream, closes the connection.
	///
	/// The stream watches the partition that is current when it starts.
	///
	/// - Parameter subsystems: The subsystems to watch, or an empty set for all.
	public nonisolated func events(for subsystems: Set<MPDSubsystem> = []) -> AsyncThrowingStream<Set<MPDSubsystem>, any Error> {
		let command = MPDCommand("idle", arguments: subsystems.map(\.rawValue).sorted())
		return dedicatedConnectionStream { connection, continuation in
			while !Task.isCancelled {
				let response = try await connection.execute(command)
				let changed = Set(response.values(for: "changed").map(MPDSubsystem.init(rawValue:)))
				if !changed.isEmpty {
					continuation.yield(changed)
				}
			}
		}
	}

	/// Streams the messages that other clients send to channels, using a dedicated connection.
	///
	/// Subscriptions belong to a connection, so this stream subscribes its own
	/// connection to `channels` and reads messages whenever `idle` reports them.
	/// Like `events(for:)`, it finishes with an error when the connection fails,
	/// and cancelling the consuming task or dropping the stream closes the connection.
	///
	/// - Parameter channels: The channels to subscribe to. Names may contain letters,
	///   digits, `_`, `-`, `:` and `.`.
	public nonisolated func messages(on channels: Set<String>) -> AsyncThrowingStream<MPDMessage, any Error> {
		let subscriptions = channels.sorted().map { MPDCommand("subscribe", $0) }
		return dedicatedConnectionStream { connection, continuation in
			_ = try await connection.executeList(subscriptions)
			while !Task.isCancelled {
				let response = try await connection.execute(MPDCommand("readmessages"))
				for message in MPDMessage.list(from: response) {
					continuation.yield(message)
				}
				_ = try await connection.execute(MPDCommand("idle", "message"))
			}
		}
	}

	/// Runs `body` on a new connection in the current partition and exposes what it yields as a stream.
	///
	/// The connection closes when `body` returns or throws, or when the stream is dropped.
	private nonisolated func dedicatedConnectionStream<Element: Sendable>(
		_ body: @escaping @Sendable (MPDConnection, AsyncThrowingStream<Element, any Error>.Continuation) async throws -> Void
	) -> AsyncThrowingStream<Element, any Error> {
		let configuration = configuration
		let makeTransport = makeTransport
		return AsyncThrowingStream { continuation in
			let task = Task {
				do {
					let connection = try await Self.open(configuration, partition: self.partition, makeTransport: makeTransport)
					do {
						try await body(connection, continuation)
					} catch {
						await connection.close()
						throw error
					}
					await connection.close()
					continuation.finish()
				} catch {
					continuation.finish(throwing: Task.isCancelled ? nil : error)
				}
			}
			continuation.onTermination = { _ in
				task.cancel()
			}
		}
	}

	/// Forgets a connection that a failed command closed, so the next call reconnects.
	private func discardIfClosed(_ failed: MPDConnection) async {
		if connection === failed, await failed.isClosed {
			connection = nil
		}
	}

	/// Opens and prepares a connection: authenticates, applies the binary chunk size and selects the partition.
	@concurrent
	private static func open(
		_ configuration: Configuration,
		partition: String?,
		makeTransport: @Sendable (Configuration) async throws -> any MPDTransport
	) async throws -> MPDConnection {
		let connection = try await MPDConnection.open(transport: makeTransport(configuration))
		do {
			if let password = configuration.password, !password.isEmpty {
				_ = try await connection.execute(MPDCommand("password", password))
			}
			if let size = configuration.binaryChunkSize, connection.serverVersion >= MPDVersion(0, 22, 4) {
				_ = try await connection.execute(MPDCommand("binarylimit", String(max(size, 64))))
			}
			if let partition {
				_ = try await connection.execute(MPDCommand("partition", partition))
			}
			return connection
		} catch {
			await connection.close()
			throw error
		}
	}
}
