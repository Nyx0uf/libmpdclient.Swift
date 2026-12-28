import Foundation

/// A high-level MPD client that connects on demand and reconnects after failures.
///
/// Commands share one connection. When the connection fails, the failing call
/// throws and the next call opens a new connection. A command is sent again only
/// when the server closed an idle connection without reading it, so a command with
/// side effects runs at most once. Cancelling a command that is waiting for its reply
/// also closes the connection; commands waiting behind it move to a new one.
///
/// Settings that the server keeps per connection (partition, tag types and protocol
/// features) are remembered and applied again to every new connection.
/// Change notifications and channel messages use separate connections, see
/// `events(for:)` and `messages(on:)`.
public actor MPDClient {
	/// How the client reaches and authenticates with the server.
	public struct Configuration: Sendable, Hashable {
		/// The server address.
		public var endpoint: MPDEndpoint

		/// The password sent after connecting, if the server requires one.
		public var password: String?

		/// How long to wait for a connection to open, including the server's greeting, the password and the settings.
		public var connectionTimeout: Duration

		/// The binary chunk size requested with `binarylimit`, in bytes, or `nil` for the server default.
		///
		/// Larger chunks fetch cover art in fewer round trips. Requires MPD 0.22.4 or later; a server whose
		/// `max_output_buffer_size` is too small for the requested size keeps its default.
		public var binaryChunkSize: Int?

		/// The partition to use after connecting, or `nil` for the server's default partition.
		public var partition: String?

		/// The tags the server includes in song responses, or `nil` for every tag.
		///
		/// Requesting only the tags an app shows makes large listings smaller and faster.
		/// Tags the server does not know, such as those of a newer MPD, are left out.
		public var tagTypes: Set<MPDTag>?

		/// The protocol features to enable after connecting (MPD 0.24 or later), or `nil` for the server defaults.
		///
		/// Features the server does not know are left out.
		public var protocolFeatures: Set<MPDProtocolFeature>?

		/// Creates a configuration.
		public init(
			endpoint: MPDEndpoint,
			password: String? = nil,
			connectionTimeout: Duration = .seconds(10),
			binaryChunkSize: Int? = 1 << 20,
			partition: String? = nil,
			tagTypes: Set<MPDTag>? = nil,
			protocolFeatures: Set<MPDProtocolFeature>? = nil
		) {
			self.endpoint = endpoint
			self.password = password
			self.connectionTimeout = connectionTimeout
			self.binaryChunkSize = binaryChunkSize
			self.partition = partition
			self.tagTypes = tagTypes
			self.protocolFeatures = protocolFeatures
		}
	}

	/// Per-connection server settings applied to every new connection.
	struct Session: Sendable, Hashable {
		/// The partition to select, or `nil` for the default partition.
		var partition: String?

		/// The tags to request, or `nil` for every tag.
		var tagTypes: Set<MPDTag>?

		/// The protocol features to enable, or `nil` for the server defaults.
		var protocolFeatures: Set<MPDProtocolFeature>?
	}

	/// The configuration used for every connection this client opens.
	public nonisolated let configuration: Configuration

	/// The per-connection settings applied to every new connection; starts from the
	/// configuration and follows `switchPartition(to:)`, `setTagTypes(_:)` and `setProtocolFeatures(_:)`.
	var session: Session

	/// The partition every new connection switches to, or `nil` for the default partition.
	public var partition: String? {
		session.partition
	}

	/// The open command connection, if any.
	private var connection: MPDConnection?

	/// The connection attempt in progress, shared by concurrent callers.
	private var pendingConnection: Task<MPDConnection, any Error>?

	/// Incremented by `disconnect()`, so a connection attempt it abandoned neither stores its result nor clears a newer attempt.
	private var connectionGeneration = 0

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
		session = Session(
			partition: configuration.partition,
			tagTypes: configuration.tagTypes,
			protocolFeatures: configuration.protocolFeatures
		)
	}

	/// Creates a client for a TCP server.
	public init(host: String, port: UInt16 = 6600, password: String? = nil) {
		self.init(configuration: Configuration(endpoint: .host(host, port: port), password: password))
	}

	/// Returns the open connection, opening and authenticating one if needed.
	///
	/// - Throws: `MPDError.connectionClosed` when `disconnect()` runs while the connection is opening.
	@discardableResult
	public func connect() async throws -> MPDConnection {
		while let current = connection {
			if await !current.isClosed {
				return current
			}
			// Another caller may have replaced the connection while this one checked it.
			if connection === current {
				connection = nil
			}
		}
		let generation = connectionGeneration
		if let pendingConnection {
			let opened = try await pendingConnection.value
			guard connectionGeneration == generation else {
				// `disconnect()` abandoned this connection; the caller that started it closes it.
				throw MPDError.connectionClosed
			}

			return opened
		}
		let configuration = configuration
		let session = session
		let makeTransport = makeTransport
		let task = Task {
			try await Self.open(configuration, session: session, makeTransport: makeTransport)
		}
		pendingConnection = task
		let opened: MPDConnection
		do {
			opened = try await task.value
		} catch {
			// After `disconnect()`, `pendingConnection` may already belong to a newer attempt.
			if connectionGeneration == generation {
				pendingConnection = nil
			}
			throw error
		}
		guard connectionGeneration == generation else {
			// `disconnect()` ran while the connection was opening; it must not come back.
			await opened.close()
			throw MPDError.connectionClosed
		}

		pendingConnection = nil
		connection = opened
		return opened
	}

	/// Closes the command connection and abandons any connection being opened. The next command reconnects.
	public func disconnect() async {
		connectionGeneration += 1
		pendingConnection?.cancel()
		pendingConnection = nil
		let closing = connection
		connection = nil
		await closing?.close()
	}

	/// The protocol version of the server, connecting if needed.
	public var serverVersion: MPDVersion {
		get async throws {
			try await connect().serverVersion
		}
	}

	/// Sends one command on the shared connection.
	///
	/// When the server has closed the connection for inactivity (its `connection_timeout`,
	/// 60 seconds by default) before reading the command, the command is sent once more
	/// on a new connection. Commands the server may have run are never repeated.
	@discardableResult
	public func execute(_ command: MPDCommand) async throws -> MPDResponse {
		try await withReconnection { try await $0.execute(command) }
	}

	/// Sends a command whose response carries no data.
	func run(_ name: String, _ arguments: String...) async throws {
		_ = try await execute(MPDCommand(name, arguments: arguments))
	}

	/// Sends commands as one command list on the shared connection, reconnecting like `execute(_:)`.
	@discardableResult
	public func executeList(_ commands: [MPDCommand]) async throws -> [MPDResponse] {
		try await withReconnection { try await $0.executeList(commands) }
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
					let connection = try await Self.open(configuration, session: self.session, makeTransport: makeTransport)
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

	/// Runs an exchange on the shared connection, once more on a new connection if the server
	/// closed the old one without reading the request.
	///
	/// An exchange that never started, because another caller's cancellation closed the connection first,
	/// moves to a new connection as often as needed, unless `disconnect()` was called meanwhile.
	private func withReconnection<Result: Sendable>(_ exchange: (MPDConnection) async throws -> Result) async throws -> Result {
		let generation = connectionGeneration
		var mayResend = true
		while true {
			let connection = try await connect()
			do {
				return try await exchange(connection)
			} catch {
				await discardIfClosed(connection)
				guard case MPDError.connectionClosed = error else {
					throw error
				}

				if await connection.closedByCancellation, connectionGeneration == generation {
					try Task.checkCancellation()
				} else if mayResend, await connection.closedByServerBeforeReply {
					mayResend = false
				} else {
					throw error
				}
			}
		}
	}

	/// Forgets a connection that a failed command closed, so the next call reconnects.
	private func discardIfClosed(_ failed: MPDConnection) async {
		if connection === failed, await failed.isClosed {
			connection = nil
		}
	}

	/// Sends commands in command lists of at most about 1 MiB each, below MPD's default
	/// `max_command_list_size` of 2 MiB. Lists after a failing one are not sent.
	func executeBatched(_ commands: [MPDCommand]) async throws {
		let limit = 1 << 20
		var batch: [MPDCommand] = []
		var size = 0
		for command in commands {
			let length = try command.encoded().utf8.count
			if !batch.isEmpty, size + length > limit {
				try await executeList(batch)
				batch.removeAll(keepingCapacity: true)
				size = 0
			}
			batch.append(command)
			size += length
		}
		if !batch.isEmpty {
			try await executeList(batch)
		}
	}

	/// Throws `MPDError.unsupportedByServer` when the server is older than `minimum`, connecting if needed.
	func require(_ minimum: MPDVersion, for command: String) async throws {
		let version = try await serverVersion
		guard version >= minimum else {
			throw MPDError.unsupportedByServer(command: command, minimumVersion: minimum, serverVersion: version)
		}
	}

	/// Whether the server's protocol version is at least `version`, connecting if needed.
	public func supports(_ version: MPDVersion) async throws -> Bool {
		try await serverVersion >= version
	}

	/// Opens and prepares a connection within the configured timeout.
	@concurrent
	private static func open(
		_ configuration: Configuration,
		session: Session,
		makeTransport: @Sendable (Configuration) async throws -> any MPDTransport
	) async throws -> MPDConnection {
		let deadline = ContinuousClock.now + configuration.connectionTimeout
		let transport = try await makeTransport(configuration)
		return try await transport.withDeadline(deadline) {
			try await prepare(MPDConnection.open(transport: transport), configuration, session: session)
		}
	}

	/// Authenticates a new connection, then applies the binary chunk size and the session settings.
	private static func prepare(
		_ connection: MPDConnection,
		_ configuration: Configuration,
		session: Session
	) async throws -> MPDConnection {
		do {
			if let password = configuration.password, !password.isEmpty {
				_ = try await connection.execute(MPDCommand("password", password))
			}
			if let size = configuration.binaryChunkSize, connection.serverVersion >= MPDVersion(0, 22, 4) {
				do {
					_ = try await connection.execute(MPDCommand("binarylimit", String(max(size, 64))))
				} catch let MPDError.server(ack) where ack.code == .argument {
					// The size exceeds the server's output buffer; its default chunk size works too.
				}
			}
			if let partition = session.partition {
				_ = try await connection.execute(MPDCommand("partition", partition))
			}
			if let tagTypes = session.tagTypes {
				try await applyTagTypes(tagTypes, to: connection)
			}
			if let features = session.protocolFeatures, connection.serverVersion >= MPDVersion(0, 24) {
				try await applyProtocolFeatures(features, to: connection)
			}
			return connection
		} catch {
			await connection.close()
			throw error
		}
	}

	/// Restricts song responses on a new connection to `tags`, leaving out those the server does not know.
	private static func applyTagTypes(_ tags: Set<MPDTag>, to connection: MPDConnection) async throws {
		do {
			_ = try await connection.executeList(tagTypeCommands(tags))
		} catch let MPDError.server(ack) where ack.code == .argument {
			// A new connection has every tag enabled, so `tagtypes` lists all that the server knows.
			let known = try await connection.execute(MPDCommand("tagtypes")).values(for: "tagtype").map(MPDTag.init)
			_ = try await connection.executeList(tagTypeCommands(tags.intersection(known)))
		}
	}

	/// The commands that restrict song responses to `tags`.
	static func tagTypeCommands(_ tags: Set<MPDTag>) -> [MPDCommand] {
		selectionCommands("tagtypes", tags.map(\.rawValue))
	}

	/// The `clear` and `enable` subcommands of `command` that select exactly `names`.
	///
	/// The server rejects `enable` as a whole when it does not know one of the names. Enabling them once before
	/// `clear` makes the list fail before it changes anything, instead of leaving everything disabled.
	private static func selectionCommands(_ command: String, _ names: [String]) -> [MPDCommand] {
		let clear = MPDCommand(command, "clear")
		guard !names.isEmpty else {
			return [clear]
		}

		let enable = MPDCommand(command, arguments: ["enable"] + names.sorted())
		return [enable, clear, enable]
	}

	/// Enables exactly `features` on a new connection, leaving out those the server does not know.
	private static func applyProtocolFeatures(_ features: Set<MPDProtocolFeature>, to connection: MPDConnection) async throws {
		do {
			_ = try await connection.executeList(protocolFeatureCommands(features))
		} catch let MPDError.server(ack) where ack.code == .argument {
			let known = try await connection.execute(MPDCommand("protocol", "available")).values(for: "feature").map(MPDProtocolFeature.init)
			_ = try await connection.executeList(protocolFeatureCommands(features.intersection(known)))
		}
	}

	/// The commands that enable exactly `features`.
	static func protocolFeatureCommands(_ features: Set<MPDProtocolFeature>) -> [MPDCommand] {
		selectionCommands("protocol", features.map(\.rawValue))
	}
}
