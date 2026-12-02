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
}
