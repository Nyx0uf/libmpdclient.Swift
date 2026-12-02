import Foundation

// MARK: - Client-to-client messages

/// Client-to-client message commands.
extension MPDClient {
	/// Returns the channels that at least one client is subscribed to.
	public func channels() async throws -> [String] {
		try await execute(MPDCommand("channels")).values(for: "channel")
	}

	/// Sends a message to every client subscribed to a channel.
	///
	/// The server rejects the message when no client is subscribed to the channel.
	/// To receive messages, use `messages(on:)`.
	public func sendMessage(_ text: String, to channel: String) async throws {
		try await run("sendmessage", channel, text)
	}
}
