/// One MPD protocol command: a name followed by quoted arguments on a single line.
public struct MPDCommand: Sendable, Hashable, CustomStringConvertible {
	/// The command name, such as `play` or `find`.
	public let name: String

	/// The unescaped argument values, quoted when the command is encoded.
	public let arguments: [String]

	/// Creates a command from a name and a variadic list of arguments.
	public init(_ name: String, _ arguments: String...) {
		self.init(name, arguments: arguments)
	}

	/// Creates a command from a name and an array of arguments.
	public init(_ name: String, arguments: [String]) {
		self.name = name
		self.arguments = arguments
	}

	/// The command as it is written to the socket, without the trailing newline.
	public var description: String {
		([name] + arguments.map(Self.quote)).joined(separator: " ")
	}

	/// Returns the wire form of the command, terminated by a newline.
	///
	/// The protocol is line-based, so an argument that contains a line feed is rejected. The error leaves the
	/// argument out, since it may be a password.
	public func encoded() throws(MPDError) -> String {
		guard !name.isEmpty, !name.contains(where: { $0 == " " || $0.isNewline }) else {
			throw .invalidArgument("Invalid command name \(name.debugDescription)")
		}

		// Only a line feed ends a command: file names and tags may contain other line separators.
		if arguments.contains(where: { $0.utf8.contains(UInt8(ascii: "\n")) }) {
			throw .invalidArgument("An argument of \(name) contains a line break")
		}
		return description + "\n"
	}

	/// Wraps a value in double quotes, escaping backslashes and double quotes as the protocol requires.
	///
	/// Works on Unicode scalars: a quote followed by a combining mark is a single `Character` that does not equal `"`.
	public static func quote(_ value: String) -> String {
		var result = "\"".unicodeScalars
		for scalar in value.unicodeScalars {
			if scalar == "\\" || scalar == "\"" {
				result.append("\\")
			}
			result.append(scalar)
		}
		result.append("\"")
		return String(result)
	}
}

/// Formats position ranges and windows as `START:END` protocol arguments.
enum MPDRangeArgument {
	/// Formats a half-open range of queue positions or result indices.
	static func format(_ range: Range<Int>) -> String {
		"\(range.lowerBound):\(range.upperBound)"
	}

	/// Formats an open-ended range that runs to the end of the list.
	static func format(_ range: PartialRangeFrom<Int>) -> String {
		"\(range.lowerBound):"
	}
}
