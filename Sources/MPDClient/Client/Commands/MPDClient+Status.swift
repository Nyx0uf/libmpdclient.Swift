import Foundation

// MARK: - Status

/// Status commands.
extension MPDClient {
	/// Returns the player and queue state.
	public func status() async throws -> MPDStatus {
		try await MPDStatus(response: execute(MPDCommand("status")))
	}

	/// Returns the current song, or `nil` when the queue has no current song.
	public func currentSong() async throws -> MPDSong? {
		try await MPDSong.list(from: execute(MPDCommand("currentsong"))).first
	}

	/// Returns database and playback statistics.
	public func stats() async throws -> MPDStats {
		try await MPDStats(response: execute(MPDCommand("stats")))
	}

	/// Clears the error reported in `MPDStatus.error`.
	public func clearError() async throws {
		try await run("clearerror")
	}

	/// Sends a command whose response carries no data.
	func run(_ name: String, _ arguments: String...) async throws {
		_ = try await execute(MPDCommand(name, arguments: arguments))
	}
}
