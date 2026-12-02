import Foundation

// MARK: - Outputs

/// Output commands.
extension MPDClient {
	/// Returns the audio outputs.
	public func outputs() async throws -> [MPDOutput] {
		try await execute(MPDCommand("outputs")).groups(startingWith: ["outputid"]).compactMap(MPDOutput.init)
	}

	/// Enables or disables an audio output.
	public func setOutput(_ id: Int, enabled: Bool) async throws {
		try await run(enabled ? "enableoutput" : "disableoutput", String(id))
	}

	/// Toggles an audio output.
	public func toggleOutput(_ id: Int) async throws {
		try await run("toggleoutput", String(id))
	}

	/// Sets a runtime attribute of an output, such as `dop` or `allowed_formats` (MPD 0.22 or later).
	public func setOutputAttribute(_ id: Int, _ name: String, to value: String) async throws {
		try await require(MPDVersion(0, 22), for: "outputset")
		try await run("outputset", String(id), name, value)
	}
}
