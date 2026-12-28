import Foundation

// MARK: - Connection settings

/// Connection settings commands.
extension MPDClient {
	/// Checks that the server answers, connecting if needed.
	public func ping() async throws {
		try await run("ping")
	}

	/// Shuts the server down, then closes this client's connection.
	///
	/// The server closes every connection without replying, so that counts as success.
	public func killServer() async throws {
		// An idle connection the server already closed looks the same as a successful `kill`, so replace it first.
		try await ping()
		let connection = try await connect()
		do {
			_ = try await connection.execute(MPDCommand("kill"))
		} catch MPDError.connectionClosed {
			// Expected when the server exits without answering; otherwise `kill` was never sent.
			guard await connection.closedByServerBeforeReply else {
				throw MPDError.connectionClosed
			}
		}
		await disconnect()
	}

	/// Returns the tags the server currently includes in song responses on this connection.
	public func tagTypes() async throws -> [MPDTag] {
		try await execute(MPDCommand("tagtypes")).values(for: "tagtype").map(MPDTag.init)
	}

	/// Returns every tag the server supports, whether or not it is enabled (MPD 0.24 or later).
	public func availableTagTypes() async throws -> [MPDTag] {
		try await require(MPDVersion(0, 24), for: "tagtypes available")
		return try await execute(MPDCommand("tagtypes", "available")).values(for: "tagtype").map(MPDTag.init)
	}

	/// Limits song responses to `tags`, or restores every tag with `nil`.
	///
	/// The choice is kept for later reconnections. When the server does not know one of the tags,
	/// it rejects the call and the previous choice stays in effect.
	public func setTagTypes(_ tags: Set<MPDTag>?) async throws {
		try await executeList(tags.map(Self.tagTypeCommands) ?? [MPDCommand("tagtypes", "all")])
		session.tagTypes = tags
	}

	/// Returns the protocol features enabled on this connection (MPD 0.24 or later).
	public func protocolFeatures() async throws -> [MPDProtocolFeature] {
		try await require(MPDVersion(0, 24), for: "protocol")
		return try await execute(MPDCommand("protocol")).values(for: "feature").map(MPDProtocolFeature.init)
	}

	/// Returns every protocol feature the server supports (MPD 0.24 or later).
	public func availableProtocolFeatures() async throws -> [MPDProtocolFeature] {
		try await require(MPDVersion(0, 24), for: "protocol available")
		return try await execute(MPDCommand("protocol", "available")).values(for: "feature").map(MPDProtocolFeature.init)
	}

	/// Enables exactly `features` (MPD 0.24 or later). The choice is kept for later reconnections.
	///
	/// When the server does not know one of the features, it rejects the call and the previous choice stays in effect.
	public func setProtocolFeatures(_ features: Set<MPDProtocolFeature>) async throws {
		try await require(MPDVersion(0, 24), for: "protocol")
		try await executeList(Self.protocolFeatureCommands(features))
		session.protocolFeatures = features
	}
}

// MARK: - Reflection

/// Reflection commands.
extension MPDClient {
	/// Returns the commands this connection may run, given its password and permissions.
	public func commands() async throws -> [String] {
		try await execute(MPDCommand("commands")).values(for: "command")
	}

	/// Returns the commands this connection may not run.
	public func unavailableCommands() async throws -> [String] {
		try await execute(MPDCommand("notcommands")).values(for: "command")
	}

	/// Returns the URL schemes the server can play, such as `http://`.
	public func urlHandlers() async throws -> [String] {
		try await execute(MPDCommand("urlhandlers")).values(for: "handler")
	}

	/// Returns the decoder plugins and the file types they handle.
	public func decoders() async throws -> [MPDDecoderPlugin] {
		try await MPDDecoderPlugin.list(from: execute(MPDCommand("decoders")))
	}

	/// Returns server configuration values such as `music_directory`.
	///
	/// The server answers only on local (Unix socket) connections.
	public func serverConfiguration() async throws -> [String: String] {
		let pairs = try await execute(MPDCommand("config")).pairs
		return Dictionary(pairs.map { ($0.key, $0.value) }) { _, last in last }
	}
}
