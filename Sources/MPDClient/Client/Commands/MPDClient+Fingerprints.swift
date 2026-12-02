import Foundation

// MARK: - Fingerprints

/// Fingerprint commands.
extension MPDClient {
	/// Returns the Chromaprint fingerprint of a song, for lookups such as AcoustID (MPD 0.22 or later).
	///
	/// The server must be built with Chromaprint; decoding the song can take a few seconds.
	public func fingerprint(for uri: String) async throws -> String {
		try await require(MPDVersion(0, 22), for: "getfingerprint")
		guard let fingerprint = try await execute(MPDCommand("getfingerprint", uri)).value(for: "chromaprint") else {
			throw MPDError.malformedResponse("getfingerprint returned no chromaprint")
		}

		return fingerprint
	}
}
