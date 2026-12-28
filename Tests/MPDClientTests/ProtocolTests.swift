import Foundation
@testable import MPDClient
import Testing

/// Tests for command encoding, filter expressions and the response parser.
struct ProtocolTests {
	/// Arguments are quoted, with backslashes and double quotes escaped.
	@Test func quotesArguments() throws {
		let command = MPDCommand("add", #"Café "Live" \ Mix.flac"#)
		#expect(try command.encoded() == #"add "Café \"Live\" \\ Mix.flac""# + "\n")
	}

	/// A combining mark after a quote or backslash does not hide it from escaping.
	@Test func quotesBeforeCombiningMarks() {
		let quoted = MPDCommand.quote("a\"\u{301}\\\u{301}")
		#expect(Array(quoted.unicodeScalars) == Array("\"a\\\"\u{301}\\\\\u{301}\"".unicodeScalars))
	}

	/// A value may start with a combining mark, which Swift joins with the separator's space into one character.
	@Test(arguments: ["\u{301}abc", "\u{FE0F}abc", "\u{200D}abc"])
	func parsesValuesStartingWithCombiningMarks(_ value: String) throws {
		var parser = MPDResponseParser()
		parser.append(Data("Title: \(value)\nOK\n".utf8))
		#expect(try parser.next() == .pair(MPDPair(key: "Title", value: value)))
		#expect(try parser.next() == .ok)
	}

	/// Line breaks would split a command, so they are rejected.
	@Test func rejectsLineBreaks() {
		#expect(throws: MPDError.self) {
			try MPDCommand("add", "a\nb").encoded()
		}
	}

	/// Only a line feed ends a command, so other separators, which file names may contain, are accepted.
	@Test(arguments: ["\r", "\u{0B}", "\u{85}", "\u{2028}"])
	func acceptsOtherSeparators(_ separator: String) throws {
		#expect(try MPDCommand("add", "a\(separator)b").encoded() == "add \"a\(separator)b\"\n")
	}

	/// The error for a line break leaves out the argument, which may be a password.
	@Test func hidesRejectedArgument() {
		let error = #expect(throws: MPDError.self) {
			try MPDCommand("password", "secret\r\n").encoded()
		}
		#expect(error?.localizedDescription.contains("secret") == false)
	}

	/// An absurd binary size waits for more data instead of overflowing.
	@Test func survivesHugeBinarySize() throws {
		var parser = MPDResponseParser()
		parser.append(Data("binary: \(Int.max)\nabc".utf8))
		#expect(try parser.next() == .pair(MPDPair(key: "binary", value: String(Int.max))))
		#expect(try parser.next() == nil)
	}

	/// An empty conjunction matches every song, with or without tags.
	@Test func matchesEverythingWithoutFilters() {
		#expect(MPDFilter.and([]).expression == #"(base "")"#)
	}

	/// Filter values are escaped once in the expression and again as an argument.
	@Test func escapesFilterTwice() throws {
		let filter = MPDFilter.and([.tag(.artist, .equal, #"Guns "N" Roses"#), .not(.tag(.album, .contains, "Live"))])
		#expect(filter.expression == #"((Artist == "Guns \"N\" Roses") AND (!(Album contains "Live")))"#)
		let line = try MPDCommand("find", filter.expression).encoded()
		#expect(line == #"find "((Artist == \"Guns \\\"N\\\" Roses\") AND (!(Album contains \"Live\")))""# + "\n")
	}

	/// Pairs, terminators and acknowledgements are parsed across chunk boundaries.
	@Test func parsesChunkedResponses() throws {
		var parser = MPDResponseParser()
		var events: [MPDResponseParser.Event] = []
		for chunk in ["Artist: A", "BBA\nTitle: x: y\nO", "K\nACK [50@2] {play} No such song\n"] {
			parser.append(Data(chunk.utf8))
			while let event = try parser.next() {
				events.append(event)
			}
		}
		let ack = MPDAck(code: .noExist, commandListIndex: 2, command: "play", message: "No such song")
		#expect(events == [
			.pair(MPDPair(key: "Artist", value: "ABBA")),
			.pair(MPDPair(key: "Title", value: "x: y")),
			.ok,
			.ack(ack)
		])
	}

	/// Binary payloads are read by length, even when they contain newlines.
	@Test func parsesBinaryPayload() throws {
		var parser = MPDResponseParser()
		parser.append(Data("size: 5\nbinary: 5\nab\ncd".utf8))
		#expect(try parser.next() == .pair(MPDPair(key: "size", value: "5")))
		#expect(try parser.next() == .pair(MPDPair(key: "binary", value: "5")))
		#expect(try parser.next() == nil)
		parser.append(Data("\nOK\n".utf8))
		#expect(try parser.next() == .binary(Data("ab\ncd".utf8)))
		#expect(try parser.next() == .ok)
	}

	/// An ACK without a command name still parses.
	@Test func parsesAckWithoutCommand() {
		let ack = MPDAck(line: "ACK [5@0] {} unknown command \"foo\"")
		#expect(ack?.code == .unknown)
		#expect(ack?.command == "")
		#expect(ack?.message == "unknown command \"foo\"")
	}

	/// Versions compare numerically.
	@Test func comparesVersions() {
		#expect(MPDVersion("0.24.0") == MPDVersion(0, 24))
		#expect(MPDVersion(0, 9, 1) < MPDVersion(0, 22, 4))
		#expect(MPDVersion("x.1") == nil)
	}

	/// Known tags use canonical spelling regardless of the case the server sends.
	@Test func canonicalizesTags() {
		#expect(MPDTag(rawValue: "albumartist") == .albumArtist)
		#expect(MPDTag(rawValue: "MusicBrainz_TrackId") == .musicBrainzTrackID)
		#expect(MPDTag(rawValue: "X-Custom").rawValue == "X-Custom")
	}

	/// The AudioFormat terms use `==` for an exact format and `=~` for a mask.
	@Test func encodesAudioFormatFilters() {
		#expect(MPDFilter.audioFormat("44100:16:2").expression == #"(AudioFormat == "44100:16:2")"#)
		#expect(MPDFilter.audioFormatMatching("*:24:*").expression == #"(AudioFormat =~ "*:24:*")"#)
	}

	/// A filter needs the newest version among its terms and operators.
	@Test func computesFilterMinimumVersion() {
		#expect(MPDFilter.tag(.artist, .contains, "A").minimumVersion == MPDVersion(0, 21))
		#expect(MPDFilter.not(.tag(.artist, .equalIgnoringCase, "a")).minimumVersion == MPDVersion(0, 24))
		#expect(MPDFilter.and([.base("x"), .addedSince(Date())]).minimumVersion == MPDVersion(0, 24))
		#expect(MPDFilter.and([]).minimumVersion == MPDVersion(0, 21))
	}
}
