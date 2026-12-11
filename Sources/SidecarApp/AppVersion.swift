import Foundation
import SidecarCore

/// Version shown in the status menu and the settings window.
///
/// The bundled `Info.plist` is authoritative at runtime. A bare `swift run`
/// executable has no bundle metadata, so fall back to the shared constants that
/// `scripts/package.sh` also reads.
enum AppVersion {
    static var short: String {
        if let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           !short.isEmpty {
            return short
        }
        return SidecarCore.version
    }

    static var build: String? {
        guard let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
              !build.isEmpty else { return nil }
        return build
    }

    /// `0.1.2 (3)` in a release bundle, just `0.1.2` from `swift run`.
    static var display: String {
        build.map { "\(short) (\($0))" } ?? short
    }
}
