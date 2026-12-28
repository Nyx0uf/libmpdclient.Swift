import Foundation

// MARK: - Playback

/// Playback commands.
extension MPDClient {
	/// Starts playback at the current song, or resumes when paused.
	public func play() async throws {
		try await run("play")
	}

	/// Starts playback at a queue position.
	public func play(position: Int) async throws {
		try await run("play", String(position))
	}

	/// Starts playback at a queue entry identifier.
	public func play(id: Int) async throws {
		try await run("playid", String(id))
	}

	/// Pauses or resumes playback.
	public func setPaused(_ paused: Bool) async throws {
		try await run("pause", paused ? "1" : "0")
	}

	/// Toggles between playing and paused.
	public func togglePause() async throws {
		try await run("pause")
	}

	/// Stops playback.
	public func stop() async throws {
		try await run("stop")
	}

	/// Plays the next song in the queue.
	public func next() async throws {
		try await run("next")
	}

	/// Plays the previous song in the queue.
	public func previous() async throws {
		try await run("previous")
	}

	/// Seeks within the current song to an absolute time in seconds; negative times mean the start.
	public func seek(to seconds: TimeInterval) async throws {
		// The server reads a signed time as relative to the current position.
		try await run("seekcur", Self.format(max(seconds, 0)))
	}

	/// Seeks within the current song by a relative offset in seconds.
	public func seek(by seconds: TimeInterval) async throws {
		try await run("seekcur", (seconds < 0 ? "" : "+") + Self.format(seconds))
	}

	/// Seeks to a time in seconds within the song at a queue position.
	public func seek(position: Int, to seconds: TimeInterval) async throws {
		try await run("seek", String(position), Self.format(seconds))
	}

	/// Seeks to a time in seconds within the song with a queue identifier.
	public func seek(id: Int, to seconds: TimeInterval) async throws {
		try await run("seekid", String(id), Self.format(seconds))
	}

	/// Sets the volume from 0 to 100.
	public func setVolume(_ volume: Int) async throws {
		try await run("setvol", String(min(max(volume, 0), 100)))
	}

	/// Changes the volume by a relative amount.
	public func changeVolume(by delta: Int) async throws {
		try await run("volume", (delta < 0 ? "" : "+") + String(delta))
	}

	/// Returns the volume from 0 to 100, or `nil` when the server has no mixer (MPD 0.23 or later).
	public func volume() async throws -> Int? {
		try await require(MPDVersion(0, 23), for: "getvol")
		return try await execute(MPDCommand("getvol")).value(for: "volume").flatMap { Int($0) }
	}

	/// Turns queue repeat on or off.
	public func setRepeat(_ isOn: Bool) async throws {
		try await run("repeat", isOn ? "1" : "0")
	}

	/// Turns random order on or off.
	public func setRandom(_ isOn: Bool) async throws {
		try await run("random", isOn ? "1" : "0")
	}

	/// Sets the single mode.
	public func setSingle(_ mode: MPDOneShotMode) async throws {
		try await run("single", mode.rawValue)
	}

	/// Sets the consume mode; `oneshot` requires MPD 0.24 or later.
	public func setConsume(_ mode: MPDOneShotMode) async throws {
		if mode == .oneshot {
			try await require(MPDVersion(0, 24), for: "consume oneshot")
		}
		try await run("consume", mode.rawValue)
	}

	/// Sets the crossfade duration in whole seconds.
	public func setCrossfade(_ seconds: Int) async throws {
		try await run("crossfade", String(max(seconds, 0)))
	}

	/// Sets the MixRamp threshold in decibels, used to overlap songs at matching loudness.
	public func setMixRampThreshold(_ decibels: Double) async throws {
		try await run("mixrampdb", Self.format(decibels))
	}

	/// Sets the MixRamp overlap delay in seconds, or disables MixRamp with `nil`.
	public func setMixRampDelay(_ seconds: TimeInterval?) async throws {
		try await run("mixrampdelay", seconds.map(Self.format) ?? "nan")
	}

	/// Returns the replay gain mode.
	public func replayGainMode() async throws -> MPDReplayGainMode {
		let value = try await execute(MPDCommand("replay_gain_status")).value(for: "replay_gain_mode")
		guard let value, let mode = MPDReplayGainMode(rawValue: value) else {
			throw MPDError.malformedResponse("replay_gain_status has no valid mode")
		}

		return mode
	}

	/// Sets the replay gain mode.
	public func setReplayGainMode(_ mode: MPDReplayGainMode) async throws {
		try await run("replay_gain_mode", mode.rawValue)
	}

	/// Formats seconds with millisecond precision and without a trailing exponent.
	static func format(_ seconds: TimeInterval) -> String {
		seconds.formatted(.number.precision(.fractionLength(0...3)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
	}
}
