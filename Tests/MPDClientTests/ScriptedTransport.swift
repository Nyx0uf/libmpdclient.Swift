import Foundation
@testable import MPDClient
import Synchronization

/// An in-memory transport that plays a scripted server: each expected request triggers a canned reply.
final class ScriptedTransport: MPDTransport {
	/// One expected request and the bytes the server answers with.
	struct Step: Sendable {
		/// The exact text the client is expected to send.
		var request: String

		/// The text the server replies with, possibly split into chunks.
		var reply: [String]

		/// Whether the server closes the connection after replying.
		var closesConnection = false
	}

	/// Mutable state shared between the client and the test.
	private struct State {
		/// Chunks ready to be received.
		var inbox: [Data] = []

		/// The receive call waiting for the next chunk.
		var waiter: CheckedContinuation<Data, any Error>?

		/// The steps not reached yet.
		var script: [Step]

		/// Every request sent so far.
		var sent: [String] = []

		/// Whether the transport is closed.
		var isClosed = false
	}

	/// The scripted server state.
	private let state: Mutex<State>

	/// Creates a transport that greets with `greeting`, or stays silent when it is empty, and then follows `script`.
	init(greeting: String = "OK MPD 0.24.0\n", script: [Step] = []) {
		state = Mutex(State(inbox: greeting.isEmpty ? [] : [Data(greeting.utf8)], script: script))
	}

	/// The requests sent so far.
	var sent: [String] {
		state.withLock { $0.sent }
	}

	/// Whether the client closed the transport.
	var isClosed: Bool {
		state.withLock { $0.isClosed }
	}

	/// Records a request and queues the reply of the matching script step.
	func send(_ data: Data) async throws {
		let text = String(bytes: data, encoding: .utf8) ?? ""
		try state.withLock { state in
			guard !state.isClosed else {
				throw MPDError.connectionClosed
			}

			state.sent.append(text)
			guard let step = state.script.first, step.request == text else {
				throw MPDError.connectionFailed("Unexpected request \(text.debugDescription)")
			}

			state.script.removeFirst()
			for chunk in step.reply {
				Self.deliver(Data(chunk.utf8), to: &state)
			}
			if step.closesConnection {
				state.isClosed = true
				state.waiter.take()?.resume(returning: Data())
			}
		}
	}

	/// Returns the next queued chunk, waiting for one if needed; cancellation closes the transport, as in `NetworkTransport`.
	func receive() async throws -> Data {
		try await withTaskCancellationHandler {
			try await withCheckedThrowingContinuation { continuation in
				state.withLock { state in
					if !state.inbox.isEmpty {
						continuation.resume(returning: state.inbox.removeFirst())
					} else if state.isClosed {
						continuation.resume(returning: Data())
					} else {
						state.waiter = continuation
					}
				}
			}
		} onCancel: {
			close()
		}
	}

	/// Pushes unsolicited server bytes, such as an `idle` reply.
	func push(_ text: String) {
		state.withLock { Self.deliver(Data(text.utf8), to: &$0) }
	}

	/// Closes the transport and wakes any waiting receive with end of stream.
	func close() {
		state.withLock { state in
			state.isClosed = true
			state.waiter.take()?.resume(returning: Data())
		}
	}

	/// Hands a chunk to the waiting receive, or queues it.
	private static func deliver(_ data: Data, to state: inout State) {
		if let waiter = state.waiter.take() {
			waiter.resume(returning: data)
		} else {
			state.inbox.append(data)
		}
	}
}
