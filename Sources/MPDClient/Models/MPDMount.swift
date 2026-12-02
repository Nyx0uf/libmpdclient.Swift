/// A storage mounted into the music directory.
public struct MPDMount: Sendable, Hashable, Identifiable {
	/// The mount point relative to the music directory; empty for the root music directory.
	public var path: String

	/// The storage URI, such as `nfs://server/music` or a local path, when the server reports it.
	public var storage: String?

	/// The mount point, unique on the server.
	public var id: String {
		path
	}

	/// Creates a mount description.
	public init(path: String, storage: String? = nil) {
		self.path = path
		self.storage = storage
	}

	/// Parses the response to `listmounts`.
	static func list(from response: MPDResponse) -> [MPDMount] {
		response.groups(startingWith: ["mount"]).map { pairs in
			MPDMount(path: pairs[0].value, storage: MPDFields(pairs.dropFirst())["storage"])
		}
	}
}

/// A storage found on the local network that can be mounted.
public struct MPDNeighbor: Sendable, Hashable, Identifiable {
	/// The storage URI to pass to `mount`, such as `smb://server/share`.
	public var uri: String

	/// The display name of the storage.
	public var name: String?

	/// The storage URI, unique on the server.
	public var id: String {
		uri
	}

	/// Creates a neighbor description.
	public init(uri: String, name: String? = nil) {
		self.uri = uri
		self.name = name
	}

	/// Parses the response to `listneighbors`.
	static func list(from response: MPDResponse) -> [MPDNeighbor] {
		response.groups(startingWith: ["neighbor"]).map { pairs in
			MPDNeighbor(uri: pairs[0].value, name: MPDFields(pairs.dropFirst())["name"])
		}
	}
}
