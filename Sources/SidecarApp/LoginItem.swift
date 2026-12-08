import Foundation

/// Login item via a user LaunchAgent. Writing the plist takes effect at the
/// next login; disabling removes it immediately (and boots out the session).
enum LoginItem {
    static let label = "app.notionalia"
    private static let legacyLabel = "com.dean.notionalia"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static var executablePath: String {
        if let url = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            return url.path
        }
        return URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            let directory = plistURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [executablePath],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Interactive",
                "StandardOutPath": "/tmp/notionalia-launch.log",
                "StandardErrorPath": "/tmp/notionalia-launch.log",
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist,
                                                          format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
            Log.write("login item: enabled -> \(plistURL.path) (\(executablePath))")
        } else {
            _ = run(["bootout", "gui/\(getuid())/\(label)"])
            try? FileManager.default.removeItem(at: plistURL)
            Log.write("login item: disabled")
        }
    }

    /// Repairs a login item whose recorded binary no longer exists — e.g. an
    /// agent written by the pre-rename build, or a moved/thinned build. Only
    /// touches the plist when the old path is gone, so a deliberate choice
    /// between the dev build and the packaged app is preserved.
    static func reconcile() {
        migrateLegacyLabel()
        guard isEnabled,
              let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data,
                                                                      options: [],
                                                                      format: nil) as? [String: Any],
              let arguments = plist["ProgramArguments"] as? [String],
              let path = arguments.first,
              !FileManager.default.fileExists(atPath: path) else { return }
        try? setEnabled(true)
        Log.write("login item: repaired stale path \(path)")
    }

    /// The pre-rename agent used `com.dean.notionalia`. Remove it and, if the
    /// user had login launch on, write the new label instead.
    private static func migrateLegacyLabel() {
        let legacy = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(legacyLabel).plist")
        guard FileManager.default.fileExists(atPath: legacy.path) else { return }
        _ = run(["bootout", "gui/\(getuid())/\(legacyLabel)"])
        let alreadyEnabled = isEnabled
        try? FileManager.default.removeItem(at: legacy)
        if !alreadyEnabled { try? setEnabled(true) }
        Log.write("login item: migrated legacy agent \(legacyLabel)")
    }

    @discardableResult
    private static func run(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return -1
        }
    }
}
