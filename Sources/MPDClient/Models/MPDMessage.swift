/// A message that a client sent to a channel with `sendmessage`.
public struct MPDMessage: Sendable, Hashable {
	/// The channel the message was sent to.
	public var channel: String

	/// The message text.
	public var text: String

	/// Creates a message.
	public init(channel: String, text: String) {
		self.channel = channel
		self.text = text
	}

	/// Parses the response to `readmessages`, where each `channel` line is followed by its `message`.
	static func list(from response: MPDResponse) -> [MPDMessage] {
		response.groups(startingWith: ["channel"]).compactMap { pairs in
			MPDFields(pairs.dropFirst())["message"].map { MPDMessage(channel: pairs[0].value, text: $0) }
		}
	}
}
