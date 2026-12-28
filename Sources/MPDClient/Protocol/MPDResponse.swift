import Foundation

/// One `key: value` line of a server response.
public struct MPDPair: Sendable, Hashable {
	/// The key before the first `: `, such as `file` or `Artist`.
	public let key: String

	/// The value after the first `: `, unescaped.
	public let value: String

	/// Creates a pair from a key and value.
	public init(key: String, value: String) {
		self.key = key
		self.value = value
	}

	/// Splits a `name=value` text at the first `=`, even when a combining mark follows it; a missing `=` gives an empty value.
	static func splitAssignment(_ text: String) -> (name: String, value: String) {
		let scalars = text.unicodeScalars
		guard let equals = scalars.firstIndex(of: "=") else {
			return (text, "")
		}

		return (String(scalars[..<equals]), String(scalars[scalars.index(after: equals)...]))
	}
}

/// The complete, successful response to one command.
public struct MPDResponse: Sendable, Hashable {
	/// The `key: value` lines in the order the server sent them.
	public var pairs: [MPDPair]

	/// The binary payload that followed a `binary: N` line, if any.
	public var binary: Data?

	/// Creates a response from its pairs and optional binary payload.
	public init(pairs: [MPDPair] = [], binary: Data? = nil) {
		self.pairs = pairs
		self.binary = binary
	}

	/// Returns the first value for a key, compared case-insensitively.
	public func value(for key: String) -> String? {
		pairs.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
	}

	/// Returns every value for a key, compared case-insensitively, in order.
	public func values(for key: String) -> [String] {
		pairs.filter { $0.key.caseInsensitiveCompare(key) == .orderedSame }.map(\.value)
	}

	/// Splits the pairs into groups, each starting at a pair whose key is in `keys`.
	///
	/// Pairs before the first delimiter are dropped. Keys are compared case-insensitively.
	public func groups(startingWith keys: Set<String>) -> [[MPDPair]] {
		let delimiters = Set(keys.map { $0.lowercased() })
		var groups: [[MPDPair]] = []
		for pair in pairs {
			if delimiters.contains(pair.key.lowercased()) {
				groups.append([pair])
			} else if !groups.isEmpty {
				groups[groups.count - 1].append(pair)
			}
		}
		return groups
	}
}

/// Keyed access to one group of pairs, used by the model parsers.
struct MPDFields {
	/// The values by lowercased key; the last occurrence of a key wins.
	private let storage: [String: String]

	/// Indexes a group of pairs by lowercased key.
	init(_ pairs: some Sequence<MPDPair>) {
		var storage: [String: String] = [:]
		for pair in pairs {
			storage[pair.key.lowercased()] = pair.value
		}
		self.storage = storage
	}

	/// Returns the raw value for a key, compared case-insensitively.
	subscript(_ key: String) -> String? {
		storage[key.lowercased()]
	}

	/// Returns the value for a key as an integer.
	func int(_ key: String) -> Int? {
		self[key].flatMap { Int($0) }
	}

	/// Returns the value for a key as a floating-point number.
	func double(_ key: String) -> Double? {
		self[key].flatMap { Double($0) }
	}

	/// Returns the value for a key as a `0`/`1` flag.
	func bool(_ key: String) -> Bool? {
		self[key].map { $0 == "1" }
	}

	/// Returns the value for a key parsed as an ISO 8601 date.
	func date(_ key: String) -> Date? {
		self[key].flatMap { try? Date($0, strategy: .iso8601) }
	}

	/// Returns the value for a key parsed as a UNIX timestamp in seconds.
	func timestamp(_ key: String) -> Date? {
		self[key].flatMap { TimeInterval($0) }.map { Date(timeIntervalSince1970: $0) }
	}
}
