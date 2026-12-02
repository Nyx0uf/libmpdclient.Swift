/// The package's calendar version, `YEAR.RELEASE`, where the release number restarts at 1 each year.
/// Git tags always carry three components (`YEAR.RELEASE.PATCH`) so SwiftPM can resolve them.
/// `Scripts/release.sh` is the only writer of these values; `Scripts/check-version.sh` keeps them in step with the tags.
public enum LibMPDClientVersion {
	/// Release year, in the Gregorian calendar.
	public static let year = 2026
	/// Release number within `year`, starting at 1.
	public static let release = 1
	/// Bug-fix number within `year.release`, starting at 0.
	public static let patch = 0

	/// Display form: `YEAR.RELEASE`, followed by `.PATCH` only for bug-fix releases.
	public static var string: String {
		patch == 0 ? "\(year).\(release)" : "\(year).\(release).\(patch)"
	}

	/// Three-component form used for git tags and SwiftPM version requirements.
	public static var tag: String {
		"\(year).\(release).\(patch)"
	}
}
