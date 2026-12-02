import Foundation

// MARK: - Cover art

/// Cover art commands.
extension MPDClient {
	/// Returns the cover file (such as `cover.jpg`) in the song's directory, or `nil` if there is none.
	public func albumArt(for uri: String) async throws -> Data? {
		try await readBinary("albumart", uri: uri)
	}

	/// Returns the picture embedded in the song file, or `nil` if there is none (MPD 0.22 or later).
	public func embeddedPicture(for uri: String) async throws -> Data? {
		try await require(MPDVersion(0, 22), for: "readpicture")
		return try await readBinary("readpicture", uri: uri)
	}

	/// Fetches a binary resource chunk by chunk until its announced size is reached.
	private func readBinary(_ command: String, uri: String) async throws -> Data? {
		var data = Data()
		var size: Int?
		repeat {
			let response: MPDResponse
			do {
				response = try await execute(MPDCommand(command, uri, String(data.count)))
			} catch let MPDError.server(ack) where ack.code == .noExist {
				return nil
			}
			guard let chunk = response.binary, let total = response.value(for: "size").flatMap({ Int($0) }) else {
				// `readpicture` answers with an empty response when the file has no picture.
				return nil
			}
			guard !chunk.isEmpty || data.count >= total else {
				throw MPDError.malformedResponse("\(command) returned an empty chunk before the end")
			}

			size = total
			data.append(chunk)
		} while data.count < size ?? 0
		return data
	}
}
