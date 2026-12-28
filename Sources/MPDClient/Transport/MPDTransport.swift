import Foundation
import Network
import Synchronization

/// A bidirectional byte stream that carries MPD protocol traffic.
///
/// `MPDConnection` uses one transport for its whole lifetime and never calls
/// `send` or `receive` concurrently with itself.
public protocol MPDTransport: Sendable {
	/// Writes bytes to the server.
	///
	/// Throws `MPDError.connectionClosed` when the server had already closed the stream,
	/// so the bytes never reached it; other failures throw other errors.
	func send(_ data: Data) async throws

	/// Returns the next chunk of received bytes; an empty chunk means the server closed the stream.
	func receive() async throws -> Data

	/// Closes the stream; pending and later calls fail or return an empty chunk.
	func close()
}

/// Time limits for exchanges on a transport.
extension MPDTransport {
	/// Runs `body`, closing the transport and throwing `MPDError.timedOut` if it has not finished by `deadline`.
	func withDeadline<Result: Sendable>(_ deadline: ContinuousClock.Instant, _ body: () async throws -> Result) async throws -> Result {
		// Whichever side claims the outcome first decides it, so a finished body never returns a closed transport.
		let isDecided = Mutex(false)
		/// Claims the outcome, returning `false` when the other side already did.
		let claim: @Sendable () -> Bool = {
			isDecided.withLock { isDecided in
				defer {
					isDecided = true
				}
				return !isDecided
			}
		}
		return try await withThrowingTaskGroup(of: Void.self) { group in
			group.addTask {
				try await Task.sleep(until: deadline, clock: .continuous)
				if claim() {
					close()
				}
			}
			defer {
				group.cancelAll()
			}
			do {
				let result = try await body()
				guard claim() else {
					throw MPDError.timedOut
				}

				return result
			} catch {
				throw claim() ? error : MPDError.timedOut
			}
		}
	}
}

/// Where an MPD server listens.
public enum MPDEndpoint: Sendable, Hashable, CustomStringConvertible {
	/// A host name or IP address and TCP port.
	case host(String, port: UInt16 = 6600)

	/// A local Unix domain socket path; useful on macOS only.
	case unixSocket(path: String)

	/// A Bonjour service, as found by browsing for `_mpd._tcp`.
	case service(name: String, type: String = "_mpd._tcp", domain: String = "local.")

	/// A readable form of the endpoint.
	public var description: String {
		switch self {
			case let .host(host, port):
				host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"

			case let .unixSocket(path):
				path

			case let .service(name, type, domain):
				"\(name).\(type).\(domain)"
		}
	}

	/// The Network framework endpoint for this address.
	func networkEndpoint() throws(MPDError) -> NWEndpoint {
		switch self {
			case let .host(host, port):
				guard let port = NWEndpoint.Port(rawValue: port), port != .any else {
					throw .invalidArgument("Invalid port \(port)")
				}

				return .hostPort(host: NWEndpoint.Host(host), port: port)

			case let .unixSocket(path):
				return .unix(path: path)

			case let .service(name, type, domain):
				return .service(name: name, type: type, domain: domain, interface: nil)
		}
	}
}

/// A TCP or Unix socket transport built on `NWConnection`.
public final class NetworkTransport: MPDTransport {
	/// The largest chunk requested from the connection in one receive.
	private static let maximumChunkSize = 1 << 16

	/// The underlying connection, cancelled by `close()`.
	private let connection: NWConnection

	/// The serial queue the connection delivers its callbacks on.
	private let queue = DispatchQueue(label: "MPDClient.NetworkTransport")

	/// Wraps a connection that has not been started.
	private init(connection: NWConnection) {
		self.connection = connection
	}

	/// Cancels the connection, which Network.framework otherwise keeps open after the last reference is gone.
	deinit {
		connection.cancel()
	}

	/// How long a TCP connection stays silent before keepalive probes start, in seconds.
	private static let keepaliveIdle = 30

	/// The interval between keepalive probes, in seconds.
	private static let keepaliveInterval = 10

	/// How many unanswered keepalive probes fail the connection.
	private static let keepaliveCount = 3

	/// Opens a connection and waits until it is ready.
	///
	/// TCP connections send keepalive probes, so a server that disappears (such as after
	/// a network change) fails pending calls within about a minute instead of never.
	///
	/// - Parameters:
	///   - endpoint: The server address.
	///   - timeout: How long to wait for the connection before failing with `MPDError.timedOut`.
	public static func connect(to endpoint: MPDEndpoint, timeout: Duration = .seconds(10)) async throws -> NetworkTransport {
		let transport = try NetworkTransport(connection: NWConnection(to: endpoint.networkEndpoint(), using: parameters(for: endpoint)))
		try await transport.start(timeout: timeout)
		return transport
	}

	/// The connection parameters: TCP with keepalive, or plain parameters for a Unix socket.
	private static func parameters(for endpoint: MPDEndpoint) -> NWParameters {
		if case .unixSocket = endpoint {
			return .tcp
		}
		let options = NWProtocolTCP.Options()
		options.enableKeepalive = true
		options.keepaliveIdle = keepaliveIdle
		options.keepaliveInterval = keepaliveInterval
		options.keepaliveCount = keepaliveCount
		return NWParameters(tls: nil, tcp: options)
	}

	/// Whether an error means the server closed or reset the connection.
	private static func isClosedByServer(_ error: NWError) -> Bool {
		guard case let .posix(code) = error else {
			return false
		}

		return code == .ECONNRESET || code == .EPIPE
	}

	/// Starts the connection and resumes once it is ready, failed or timed out.
	private func start(timeout: Duration) async throws {
		let pending = PendingContinuation()
		/// Resumes the continuation once and stops reporting state changes.
		let finish: @Sendable (Result<Void, MPDError>) -> Void = { [connection] result in
			guard let continuation = pending.take() else {
				return
			}

			connection.stateUpdateHandler = nil
			if case .failure = result {
				connection.cancel()
			}
			continuation.resume(with: result)
		}
		try await withTaskCancellationHandler {
			try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
				pending.store(continuation)
				if Task.isCancelled {
					finish(.failure(.connectionClosed))
					return
				}
				connection.stateUpdateHandler = { state in
					switch state {
						case .ready:
							finish(.success(()))

						case let .waiting(error), let .failed(error):
							finish(.failure(.connectionFailed(error.localizedDescription)))

						case .cancelled:
							finish(.failure(.connectionClosed))

						case .setup, .preparing:
							break

						@unknown default:
							break
					}
				}
				connection.start(queue: queue)
				let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
				queue.asyncAfter(deadline: .now() + seconds) {
					finish(.failure(.timedOut))
				}
			}
		} onCancel: {
			finish(.failure(.connectionClosed))
		}
		try Task.checkCancellation()
	}

	/// Writes bytes and waits until the connection has processed them.
	///
	/// Throws `MPDError.connectionClosed` when the server had reset the connection.
	public func send(_ data: Data) async throws {
		try await withTaskCancellationHandler {
			try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
				connection.send(content: data, completion: .contentProcessed { error in
					if let error, Self.isClosedByServer(error) {
						continuation.resume(throwing: MPDError.connectionClosed)
					} else if let error {
						continuation.resume(throwing: MPDError.connectionFailed(error.localizedDescription))
					} else {
						continuation.resume()
					}
				})
			}
		} onCancel: { [connection] in
			connection.cancel()
		}
	}

	/// Waits for the next chunk of bytes.
	///
	/// A reset by the server counts as the end of the stream, like an orderly close.
	/// Cancelling the calling task closes the connection, since a partly read
	/// response would leave the protocol out of step.
	public func receive() async throws -> Data {
		try await withTaskCancellationHandler {
			try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
				connection.receive(minimumIncompleteLength: 1, maximumLength: Self.maximumChunkSize) { [connection] data, _, isComplete, error in
					if let data, !data.isEmpty {
						continuation.resume(returning: data)
					} else if isComplete || connection.state == .cancelled || error.map(Self.isClosedByServer) == true {
						continuation.resume(returning: Data())
					} else if let error {
						continuation.resume(throwing: MPDError.connectionFailed(error.localizedDescription))
					} else {
						continuation.resume(returning: Data())
					}
				}
			}
		} onCancel: { [connection] in
			connection.cancel()
		}
	}

	/// Cancels the connection.
	public func close() {
		connection.cancel()
	}
}

/// A continuation that the first of several racing callbacks resumes.
private final class PendingContinuation: Sendable {
	/// The continuation, cleared once taken.
	private let continuation = Mutex<CheckedContinuation<Void, any Error>?>(nil)

	/// Stores the continuation to resume.
	func store(_ continuation: CheckedContinuation<Void, any Error>) {
		self.continuation.withLock { $0 = continuation }
	}

	/// Removes and returns the continuation, or `nil` when it was already taken.
	func take() -> CheckedContinuation<Void, any Error>? {
		continuation.withLock { $0.take() }
	}
}
