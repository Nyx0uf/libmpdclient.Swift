import Foundation

// MARK: - Partitions

/// Partition commands.
extension MPDClient {
	/// Returns the names of the partitions on the server.
	public func partitions() async throws -> [String] {
		try await execute(MPDCommand("listpartitions")).values(for: "partition")
	}

	/// Moves this client to a partition, which has its own queue, player and outputs.
	///
	/// The choice is kept for later reconnections. Event streams started before the
	/// switch stay on the previous partition; start a new `events(for:)` stream.
	public func switchPartition(to name: String) async throws {
		try await run("partition", name)
		session.partition = name
	}

	/// Creates a partition.
	public func createPartition(_ name: String) async throws {
		try await run("newpartition", name)
	}

	/// Deletes a partition (MPD 0.22 or later); it must not be the current partition of any client and must have no outputs.
	public func deletePartition(_ name: String) async throws {
		try await require(MPDVersion(0, 22), for: "delpartition")
		try await run("delpartition", name)
	}

	/// Moves an output, by name, into the current partition (MPD 0.22 or later).
	public func moveOutputToCurrentPartition(_ outputName: String) async throws {
		try await require(MPDVersion(0, 22), for: "moveoutput")
		try await run("moveoutput", outputName)
	}
}
