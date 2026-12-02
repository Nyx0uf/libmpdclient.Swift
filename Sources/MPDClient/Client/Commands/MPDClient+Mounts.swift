import Foundation

// MARK: - Mounts

/// Mount commands.
extension MPDClient {
	/// Returns the storages mounted into the music directory, including the root.
	public func mounts() async throws -> [MPDMount] {
		try await MPDMount.list(from: execute(MPDCommand("listmounts")))
	}

	/// Mounts a storage URI at a path in the music directory.
	///
	/// The URI must be one of the server's storage plugins, such as `nfs://` or `smb://`; plain local paths are
	/// rejected. Mounting needs the `simple` database plugin with a `cache_directory`.
	public func mount(_ uri: String, at path: String) async throws {
		try await run("mount", path, uri)
	}

	/// Unmounts the storage at a path.
	public func unmount(_ path: String) async throws {
		try await run("unmount", path)
	}

	/// Returns the storages found on the local network by the server's neighbor plugins.
	public func neighbors() async throws -> [MPDNeighbor] {
		try await MPDNeighbor.list(from: execute(MPDCommand("listneighbors")))
	}
}
