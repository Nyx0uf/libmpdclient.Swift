import Foundation

/// An error reported by the server in an `ACK [code@index] {command} message` line.
public struct MPDAck: Sendable, Hashable, CustomStringConvertible {
	/// The error class reported by the server.
	public let code: Code

	/// The zero-based index of the failing command inside a command list, or 0 outside a list.
	public let commandListIndex: Int

	/// The name of the command that failed, empty when the server did not name one.
	public let command: String

	/// The human-readable message from the server.
	public let message: String

	/// Creates an acknowledgement from its parts.
	public init(code: Code, commandListIndex: Int, command: String, message: String) {
		self.code = code
		self.commandListIndex = commandListIndex
		self.command = command
		self.message = message
	}

	/// Parses an `ACK` line, returning `nil` when it does not follow the protocol format.
	init?(line: Substring) {
		guard line.hasPrefix("ACK [") else {
			return nil
		}

		var rest = line.dropFirst(5)
		guard let at = rest.firstIndex(of: "@"), let close = rest.firstIndex(of: "]"), at < close,
		      let code = Int(rest[..<at]), let index = Int(rest[rest.index(after: at)..<close]) else {
			return nil
		}

		rest = rest[rest.index(after: close)...].drop { $0 == " " }
		var command = ""
		if rest.first == "{", let end = rest.firstIndex(of: "}") {
			command = String(rest[rest.index(after: rest.startIndex)..<end])
			rest = rest[rest.index(after: end)...].drop { $0 == " " }
		}
		self.init(code: Code(rawValue: code), commandListIndex: index, command: command, message: String(rest))
	}

	/// The acknowledgement in the server's wire format, without the trailing newline.
	public var description: String {
		"ACK [\(code.rawValue)@\(commandListIndex)] {\(command)} \(message)"
	}

	/// The `ACK_ERROR_*` classes defined by the protocol; unknown values are preserved.
	public struct Code: RawRepresentable, Sendable, Hashable {
		/// The numeric error class.
		public let rawValue: Int

		/// Creates a code from its numeric value.
		public init(rawValue: Int) {
			self.rawValue = rawValue
		}

		/// The command is not allowed outside a command list.
		public static let notList = Code(rawValue: 1)

		/// An argument was missing or malformed.
		public static let argument = Code(rawValue: 2)

		/// The password was wrong.
		public static let password = Code(rawValue: 3)

		/// The connection lacks the permission for the command.
		public static let permission = Code(rawValue: 4)

		/// The command does not exist.
		public static let unknown = Code(rawValue: 5)

		/// The requested song, playlist, output or resource does not exist.
		public static let noExist = Code(rawValue: 50)

		/// The playlist reached its maximum length.
		public static let playlistMax = Code(rawValue: 51)

		/// A system error occurred on the server.
		public static let system = Code(rawValue: 52)

		/// A stored playlist could not be loaded.
		public static let playlistLoad = Code(rawValue: 53)

		/// A database update is already running.
		public static let updateAlready = Code(rawValue: 54)

		/// The player is not in a state that allows the command.
		public static let playerSync = Code(rawValue: 55)

		/// The target already exists.
		public static let exist = Code(rawValue: 56)
	}
}

/// Errors raised by the MPD client.
public enum MPDError: Error, Sendable, Hashable {
	/// The server rejected a command.
	case server(MPDAck)

	/// The connection was closed by either side.
	case connectionClosed

	/// The transport could not connect or failed while in use.
	case connectionFailed(String)

	/// Connecting took longer than the configured timeout.
	case timedOut

	/// The first line from the server was not an `OK MPD` greeting.
	case invalidGreeting(String)

	/// The server sent data that does not follow the protocol.
	case malformedResponse(String)

	/// A command or argument could not be encoded.
	case invalidArgument(String)

	/// The server's protocol version is older than the first version that supports a command or option.
	case unsupportedByServer(command: String, minimumVersion: MPDVersion, serverVersion: MPDVersion)

	/// Whether the error leaves the connection unusable, so the client must reconnect.
	public var isConnectionLevel: Bool {
		switch self {
			case .server, .invalidArgument, .unsupportedByServer:
				false

			case .connectionClosed, .connectionFailed, .timedOut, .invalidGreeting, .malformedResponse:
				true
		}
	}
}

/// User-facing descriptions of client errors.
extension MPDError: LocalizedError {
	/// A short description suitable for presenting to the user.
	public var errorDescription: String? {
		switch self {
			case let .server(ack):
				ack.message.isEmpty ? ack.description : ack.message

			case .connectionClosed:
				"The connection to the music server was closed."

			case let .connectionFailed(reason):
				"Could not reach the music server: \(reason)"

			case .timedOut:
				"The music server did not respond in time."

			case let .invalidGreeting(line):
				"The server is not a music player daemon (greeting: \(line))."

			case let .malformedResponse(detail):
				"The music server sent an unexpected response: \(detail)"

			case let .invalidArgument(detail):
				detail

			case let .unsupportedByServer(command, minimumVersion, serverVersion):
				"The music server (MPD \(serverVersion)) does not support \(command); MPD \(minimumVersion) or later is required."
		}
	}
}
