@testable import MPDClient
import Testing

/// Tests for the package version constant.
struct VersionTests {
	/// The display form omits a zero patch; the tag always has three components.
	@Test func formatsVersion() {
		#expect(LibMPDClientVersion.tag == "\(LibMPDClientVersion.year).\(LibMPDClientVersion.release).\(LibMPDClientVersion.patch)")
		#expect(LibMPDClientVersion.string.split(separator: ".").count == (LibMPDClientVersion.patch == 0 ? 2 : 3))
	}
}
