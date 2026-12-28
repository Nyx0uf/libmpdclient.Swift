import Foundation
@testable import MPDClient
import Testing

/// Tests for parsing sticker, mount and neighbor responses.
struct StickerMountTests {
	/// Builds a response from protocol text.
	private func response(_ text: String) throws -> MPDResponse {
		var parser = MPDResponseParser()
		parser.append(Data((text + "OK\n").utf8))
		var response = MPDResponse()
		while let event = try parser.next() {
			if case let .pair(pair) = event {
				response.pairs.append(pair)
			}
		}
		return response
	}

	/// Sticker values split at the first `=`, so values may contain `=`.
	@Test func parsesStickerList() throws {
		let stickers = try MPDStickerParser.stickers(from: response("sticker: rating=5\nsticker: note=a=b\nsticker: empty=\n"))
		#expect(stickers == ["rating": "5", "note": "a=b", "empty": ""])
	}

	/// A sticker value may start with a combining mark, which Swift joins with the `=` into one character.
	@Test func parsesStickerStartingWithCombiningMark() throws {
		let stickers = try MPDStickerParser.stickers(from: response("sticker: note=\u{301}x\n"))
		#expect(stickers == ["note": "\u{301}x"])
	}

	/// Find results pair each object line, whatever its key, with the following sticker.
	@Test func parsesStickerMatches() throws {
		let matches = try MPDStickerParser.matches(from: response("""
		file: a/one.flac
		sticker: rating=5
		playlist: Favorites
		sticker: rating=3
		Album: Kind of Blue
		sticker: rating=4

		"""))
		#expect(matches == [
			MPDStickerMatch(uri: "a/one.flac", value: "5"),
			MPDStickerMatch(uri: "Favorites", value: "3"),
			MPDStickerMatch(uri: "Kind of Blue", value: "4")
		])
	}

	/// Sticker types and sort arguments use protocol spelling.
	@Test func formatsStickerArguments() {
		#expect(MPDStickerType.tag(.albumArtist).rawValue == "AlbumArtist")
		#expect(MPDStickerSort.integerValue(descending: true).argument == "-value_int")
		#expect(MPDStickerSort.uri().argument == "uri")
	}

	/// The root mount has an empty path; other mounts report their storage.
	@Test func parsesMounts() throws {
		let mounts = try MPDMount.list(from: response("mount: \nstorage: /srv/music\nmount: nas\nstorage: nfs://nas/music\n"))
		#expect(mounts == [MPDMount(path: "", storage: "/srv/music"), MPDMount(path: "nas", storage: "nfs://nas/music")])
	}

	/// Neighbors carry a URI and an optional display name.
	@Test func parsesNeighbors() throws {
		let neighbors = try MPDNeighbor.list(from: response("neighbor: smb://nas/share\nname: NAS\nneighbor: upnp://x\n"))
		#expect(neighbors == [MPDNeighbor(uri: "smb://nas/share", name: "NAS"), MPDNeighbor(uri: "upnp://x")])
	}
}
