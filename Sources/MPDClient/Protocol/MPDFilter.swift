import Foundation

/// A filter expression for `find`, `search`, `list`, `count` and related commands.
///
/// Values are escaped inside the expression, and the whole expression is quoted again
/// as a command argument, matching the double escaping the protocol requires.
public indirect enum MPDFilter: Sendable, Hashable {
	/// Compares one tag against a value, such as `(Artist == "Nina Simone")`.
	case tag(MPDTag, Comparison, String)

	/// Compares any tag against a value.
	case anyTag(Comparison, String)

	/// Matches the song URI exactly, relative to the music directory.
	case file(String)

	/// Restricts matches to a directory and its subdirectories.
	case base(String)

	/// Matches songs modified after the given date.
	case modifiedSince(Date)

	/// Matches songs added to the database after the given date (MPD 0.24 or later).
	case addedSince(Date)

	/// Matches the audio format exactly, such as `44100:16:2`.
	case audioFormat(String)

	/// Matches the audio format against a mask, such as `44100:*:2`, where `*` matches any value of that field.
	case audioFormatMatching(String)

	/// Negates a filter.
	case not(MPDFilter)

	/// Matches when every filter matches; an empty list matches every song.
	case and([MPDFilter])

	/// Comparison operators accepted in tag expressions.
	public enum Comparison: String, Sendable, Hashable, CaseIterable {
		/// Exact, case-sensitive equality.
		case equal = "=="

		/// Exact, case-sensitive inequality.
		case notEqual = "!="

		/// Case-sensitive substring match.
		case contains

		/// Case-sensitive prefix match (MPD 0.24 or later).
		case startsWith = "starts_with"

		/// Perl-compatible regular expression match.
		case matchesRegex = "=~"

		/// Perl-compatible regular expression non-match.
		case doesNotMatchRegex = "!~"

		/// Case-insensitive equality (MPD 0.24 or later).
		case equalIgnoringCase = "eq_ci"

		/// Case-insensitive substring match (MPD 0.24 or later).
		case containsIgnoringCase = "contains_ci"

		/// Case-insensitive prefix match (MPD 0.24 or later).
		case startsWithIgnoringCase = "starts_with_ci"

		/// The oldest MPD version that understands this operator.
		public var minimumVersion: MPDVersion {
			switch self {
				case .equal, .notEqual, .contains, .matchesRegex, .doesNotMatchRegex:
					MPDVersion(0, 21)

				case .startsWith, .equalIgnoringCase, .containsIgnoringCase, .startsWithIgnoringCase:
					MPDVersion(0, 24)
			}
		}
	}

	/// The filter expression before it is quoted as a command argument.
	public var expression: String {
		switch self {
			case let .tag(tag, comparison, value):
				return "(\(tag.rawValue) \(comparison.rawValue) \(MPDCommand.quote(value)))"

			case let .anyTag(comparison, value):
				return "(any \(comparison.rawValue) \(MPDCommand.quote(value)))"

			case let .file(uri):
				return "(file == \(MPDCommand.quote(uri)))"

			case let .base(path):
				return "(base \(MPDCommand.quote(path)))"

			case let .modifiedSince(date):
				return "(modified-since \(MPDCommand.quote(Self.timestamp(date))))"

			case let .addedSince(date):
				return "(added-since \(MPDCommand.quote(Self.timestamp(date))))"

			case let .audioFormat(value):
				return "(AudioFormat == \(MPDCommand.quote(value)))"

			case let .audioFormatMatching(mask):
				return "(AudioFormat =~ \(MPDCommand.quote(mask)))"

			case let .not(filter):
				return "(!\(filter.expression))"

			case let .and(filters):
				guard filters.count > 1 else {
					return filters.first?.expression ?? MPDFilter.base("").expression
				}

				return "(" + filters.map(\.expression).joined(separator: " AND ") + ")"
		}
	}

	/// The oldest MPD version that understands this expression: 0.21, or 0.24 for `added-since`,
	/// `starts_with` and the case-insensitive comparisons.
	public var minimumVersion: MPDVersion {
		switch self {
			case let .tag(_, comparison, _), let .anyTag(comparison, _):
				return comparison.minimumVersion

			case .addedSince:
				return MPDVersion(0, 24)

			case .file, .base, .modifiedSince, .audioFormat, .audioFormatMatching:
				return MPDVersion(0, 21)

			case let .not(filter):
				return filter.minimumVersion

			case let .and(filters):
				return filters.map(\.minimumVersion).max() ?? MPDVersion(0, 21)
		}
	}

	/// Formats a date as the whole-second UNIX timestamp MPD accepts.
	private static func timestamp(_ date: Date) -> String {
		String(Int(date.timeIntervalSince1970.rounded(.down)))
	}
}

/// Sort order for `find` and `search` results.
public struct MPDSort: Sendable, Hashable {
	/// The tag, or `Last-Modified`/`Added`, that results are ordered by.
	public var key: String

	/// Whether results are ordered from the largest value down.
	public var descending: Bool

	/// Creates a sort order on a tag.
	public init(_ tag: MPDTag, descending: Bool = false) {
		self.key = tag.rawValue
		self.descending = descending
	}

	/// Sorts by the file modification time.
	public static func lastModified(descending: Bool = false) -> MPDSort {
		MPDSort(key: "Last-Modified", descending: descending)
	}

	/// Sorts by the time the song was added to the database (MPD 0.24 or later).
	public static func added(descending: Bool = false) -> MPDSort {
		MPDSort(key: "Added", descending: descending)
	}

	/// Creates a sort order on a raw key.
	private init(key: String, descending: Bool) {
		self.key = key
		self.descending = descending
	}

	/// The oldest MPD version that can sort by this key.
	var minimumVersion: MPDVersion {
		key == "Added" ? MPDVersion(0, 24) : MPDVersion(0, 21)
	}

	/// The `sort` argument value, prefixed with `-` for descending order.
	var argument: String {
		descending ? "-" + key : key
	}
}
