import Foundation
@testable import MPDClient
import Testing

/// Tests for `MPDConnection` against a scripted server.
struct ConnectionTests {
	/// The greeting provides the server version.
	@Test func readsGreeting() async throws {
		let connection = try await MPDConnection.open(transport: ScriptedTransport(greeting: "OK MPD 0.23.5\n"))
		#expect(connection.serverVersion == MPDVersion(0, 23, 5))
	}

	/// A server that does not greet like MPD is rejected and the transport closed.
	@Test func rejectsInvalidGreeting() async {
		let transport = ScriptedTransport(greeting: "220 smtp ready\n")
		await #expect(throws: MPDError.invalidGreeting("220 smtp ready")) {
			try await MPDConnection.open(transport: transport)
		}
		#expect(transport.isClosed)
	}

	/// A server ACK is thrown but leaves the connection usable.
	@Test func ackKeepsConnectionOpen() async throws {
		let transport = ScriptedTransport(script: [
			.init(request: "play \"99\"\n", reply: ["ACK [2@0] {play} Bad song index\n"]),
			.init(request: "status\n", reply: ["state: stop\n", "OK\n"])
		])
		let connection = try await MPDConnection.open(transport: transport)
		await #expect(throws: MPDError.self) {
			try await connection.execute(MPDCommand("play", "99"))
		}
		let response = try await connection.execute(MPDCommand("status"))
		#expect(response.value(for: "state") == "stop")
		#expect(await !connection.isClosed)
	}

	/// Command lists return one response per command.
	@Test func executesCommandLists() async throws {
		let transport = ScriptedTransport(script: [
			.init(
				request: "command_list_ok_begin\nstatus\ncurrentsong\ncommand_list_end\n",
				reply: ["state: play\nlist_OK\nfile: a.flac\nlist_OK\nOK\n"]
			)
		])
		let connection = try await MPDConnection.open(transport: transport)
		let responses = try await connection.executeList([MPDCommand("status"), MPDCommand("currentsong")])
		#expect(responses.map { $0.pairs.count } == [1, 1])
		#expect(responses[1].value(for: "file") == "a.flac")
	}

	/// Concurrent commands are serialized so responses are never interleaved.
	@Test func serializesConcurrentCommands() async throws {
		let script = (0..<20).map { ScriptedTransport.Step(request: "ping\n", reply: ["n: \($0)\n", "OK\n"]) }
		let connection = try await MPDConnection.open(transport: ScriptedTransport(script: script))
		let responses = try await withThrowingTaskGroup(of: MPDResponse.self) { group in
			for _ in 0..<20 {
				group.addTask { try await connection.execute(MPDCommand("ping")) }
			}
			return try await group.reduce(into: []) { $0.append($1) }
		}
		#expect(responses.allSatisfy { $0.pairs.count == 1 })
		#expect(Set(responses.compactMap { $0.value(for: "n") }) == Set((0..<20).map(String.init)))
	}

	/// Closing the connection ends a command waiting for a reply, such as `idle`.
	@Test func closeInterruptsWaitingCommand() async throws {
		let transport = ScriptedTransport(script: [.init(request: "idle\n", reply: [])])
		let connection = try await MPDConnection.open(transport: transport)
		let idle = Task {
			try await connection.execute(MPDCommand("idle"))
		}
		while transport.sent.isEmpty {
			await Task.yield()
		}
		await connection.close()
		await #expect(throws: MPDError.connectionClosed) {
			try await idle.value
		}
	}

	/// Album art arrives in several binary chunks and is reassembled.
	@Test func reassemblesBinaryChunks() async throws {
		let transport = ScriptedTransport(script: [
			.init(request: "albumart \"a.flac\" \"0\"\n", reply: ["size: 6\nbinary: 4\nabcd\nOK\n"]),
			.init(request: "albumart \"a.flac\" \"4\"\n", reply: ["size: 6\nbinary: 2\nef\nOK\n"])
		])
		let connection = try await MPDConnection.open(transport: transport)
		var data = Data()
		while data.count < 6 {
			let response = try await connection.execute(MPDCommand("albumart", "a.flac", String(data.count)))
			data.append(try #require(response.binary))
		}
		#expect(data == Data("abcdef".utf8))
	}
}
