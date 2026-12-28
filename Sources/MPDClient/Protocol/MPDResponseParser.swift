import Foundation

/// Incremental parser that turns received bytes into protocol events.
///
/// Bytes may arrive in arbitrary chunks; `next()` returns `nil` until a complete
/// line, or a complete binary payload, is buffered.
struct MPDResponseParser {
	/// One unit of a server response.
	enum Event: Sendable, Hashable {
		/// A `key: value` line.
		case pair(MPDPair)

		/// The payload announced by a preceding `binary: N` pair.
		case binary(Data)

		/// The `list_OK` that ends one response inside a command list.
		case listOK

		/// The `OK` that ends a successful response.
		case ok

		/// The `ACK` line that ends a failed response.
		case ack(MPDAck)
	}

	/// Buffered bytes not yet returned; bytes before `start` are already consumed.
	private var buffer: [UInt8] = []

	/// The offset of the first unconsumed byte in `buffer`.
	private var start = 0

	/// The length of the binary payload expected next, set by a `binary: N` pair.
	private var pendingBinaryCount: Int?

	/// Whether a `binary: N` pair announces a payload; `false` for responses whose keys come from song files.
	var readsBinary = true

	/// Creates an empty parser.
	init() {}

	/// Appends received bytes to the buffer.
	mutating func append(_ bytes: some Sequence<UInt8>) {
		if start > 0, start >= buffer.count / 2 {
			buffer.removeFirst(start)
			start = 0
		}
		buffer.append(contentsOf: bytes)
	}

	/// Whether any received bytes have not been consumed yet.
	var hasBufferedBytes: Bool {
		start < buffer.count
	}

	/// Returns the next raw line without its newline, used for the connection greeting.
	mutating func nextLine() -> String? {
		guard let newline = buffer[start...].firstIndex(of: UInt8(ascii: "\n")) else {
			return nil
		}

		// MPD sends UTF-8; repair stray invalid bytes instead of dropping the whole line.
		// swiftlint:disable:next optional_data_string_conversion
		let line = String(decoding: buffer[start..<newline], as: UTF8.self)
		start = newline + 1
		return line
	}

	/// Returns the next complete event, or `nil` when more bytes are needed.
	mutating func next() throws(MPDError) -> Event? {
		if let count = pendingBinaryCount {
			// The payload is followed by a single newline that is not part of the data.
			guard buffer.count - start > count else {
				return nil
			}

			let data = Data(buffer[start..<start + count])
			guard buffer[start + count] == UInt8(ascii: "\n") else {
				throw .malformedResponse("Binary payload is not followed by a newline")
			}

			start += count + 1
			pendingBinaryCount = nil
			return .binary(data)
		}
		guard let line = nextLine() else {
			return nil
		}

		return try event(for: line)
	}

	/// Classifies one text line, arming the binary reader when it announces a payload.
	private mutating func event(for line: String) throws(MPDError) -> Event {
		if line == "OK" {
			return .ok
		}
		if line == "list_OK" {
			return .listOK
		}
		if line.hasPrefix("ACK ") {
			guard let ack = MPDAck(line: Substring(line)) else {
				throw .malformedResponse(line)
			}

			return .ack(ack)
		}
		// Compare scalars: a value that starts with a combining mark forms one `Character` with the separator's space.
		let scalars = line.unicodeScalars
		guard let separator = scalars.firstRange(of: ": ".unicodeScalars) else {
			throw .malformedResponse(line)
		}

		let pair = MPDPair(key: String(scalars[..<separator.lowerBound]), value: String(scalars[separator.upperBound...]))
		if readsBinary, pair.key == "binary" {
			guard let count = Int(pair.value), count >= 0 else {
				throw .malformedResponse(line)
			}

			pendingBinaryCount = count
		}
		return .pair(pair)
	}
}
