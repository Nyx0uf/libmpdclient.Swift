import Foundation
@testable import MPDClient

/// Creates a client whose single connection greets with `greeting` and follows `script`, after `binarylimit` unless the server predates it.
func scriptedClient(
	_ script: [ScriptedTransport.Step],
	partition: String? = nil,
	greeting: String = "OK MPD 0.24.0\n",
	hasBinaryLimit: Bool = true
) -> (MPDClient, ScriptedTransport) {
	let setup: [ScriptedTransport.Step] = hasBinaryLimit ? [.init(request: "binarylimit \"1048576\"\n", reply: ["OK\n"])] : []
	let transport = ScriptedTransport(greeting: greeting, script: setup + script)
	let configuration = MPDClient.Configuration(endpoint: .host("test"), partition: partition)
	return (MPDClient(configuration: configuration) { _ in transport }, transport)
}

/// Parses protocol text, without its final `OK`, into a response.
func response(_ text: String) throws -> MPDResponse {
	var parser = MPDResponseParser()
	parser.append(Data((text + "OK\n").utf8))
	var response = MPDResponse()
	while let event = try parser.next() {
		if case let .pair(pair) = event {
			response.pairs.append(pair)
		}
	}
	return response
}
