import AppKit
import SidecarCore

MainActor.assumeIsolated {
    if CommandLine.arguments.contains("--doctor") {
        // Headless health check: same report as the menu's Diagnostics item.
        let store = ConfigStore()
        var report: Doctor.Report?
        Task { report = await Doctor.report(store: store) }
        while report == nil {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        print(report!.text)
        exit(report!.ok ? 0 : 1)
    }

    let demoFlag: (flag: String, mode: DemoShot.Mode, defaultPath: String)? = [
        ("--demo-shot-canvas", DemoShot.Mode.canvasChat, "docs/canvas.png"),
        ("--demo-shot-hero", DemoShot.Mode.canvasHero, "docs/canvas-hero.png"),
        ("--demo-shot", DemoShot.Mode.panel, "docs/panel.png"),
    ].first { CommandLine.arguments.contains($0.flag) }

    if let demo = demoFlag,
       let index = CommandLine.arguments.firstIndex(of: demo.flag) {
        // README screenshot with canned content: real views, no Notion reads.
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let arguments = CommandLine.arguments
        let path = index + 1 < arguments.count ? arguments[index + 1] : demo.defaultPath
        var finished: Bool?
        Task { finished = await DemoShot.render(to: URL(fileURLWithPath: path), mode: demo.mode) }
        while finished == nil {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        exit(finished == true ? 0 : 1)
    }

    if CommandLine.arguments.contains("--self-check") {
        // Headless: construct the panel with a throwaway config directory and
        // validate Auto Layout without showing a window or touching TCC.
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("sidecar-self-check-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let store = ConfigStore(baseDirectory: temporary)
        let controller = PanelController(store: store)
        controller.selfCheck()

        controller.selfCheckComposer()

        // AppKit routes ⌘C/⌘V through the main menu even for an accessory
        // app. `--self-check` builds it to prove the wiring stays.
        AppDelegate.installEditMenu()
        let editItems = NSApp.mainMenu?.items.first?.submenu?.items ?? []
        let pasteItem = editItems.first { $0.keyEquivalent == "v" }
        let copyItem = editItems.first { $0.keyEquivalent == "c" }
        let menuOK = pasteItem?.action == #selector(NSText.paste(_:))
            && copyItem?.action == #selector(NSText.copy(_:))
        print("edit menu self-check: \(menuOK ? "copy/paste wired" : "missing")")
        if !menuOK { exit(13) }

        let assets = TranscriptWebView.assetReport()
        print("web self-check: \(assets.files) required assets present")
        if !assets.missing.isEmpty {
            for path in assets.missing { print("  missing: \(path)") }
            exit(5)
        }

        let statusIcon = StatusIcon.image()
        print("menu bar self-check: \(statusIcon == nil ? "missing menubar.svg" : "template icon 18x18")")
        if statusIcon == nil { exit(6) }

        let configText = (try? String(contentsOf: store.configURL, encoding: .utf8)) ?? ""
        let hasNulls = configText.contains("\"id\" : null") && configText.contains("\"providerID\" : null")
        print("config self-check: \(hasNulls ? "model id/providerID nulls present" : "missing nulls")")
        let guardIssues = WorkspaceGuard.issues(server: store.config.mcpServer)
        print("guard self-check: \(guardIssues.isEmpty ? "intact" : guardIssues.joined(separator: "; "))")
        print("l10n self-check: \(L10n.t("app.name"))")
        if L10n.t("app.name") == "app.name" {
            print("l10n self-check: en.json missing from bundle")
            exit(3)
        }
        if !hasNulls {
            print("config self-check: expected explicit nulls in config.json")
            exit(4)
        }

        // Saving without changing anything must report success; a nil result
        // from onSave is the success path, not an error.
        let settings = SettingsWindowController(store: store)
        settings.onSave = { _, _, _, _, _ in nil }
        settings.saveForSelfCheck(hotkey: "alt+space", agent: "build", scope: "page",
                                  takeoverAIChat: true, login: false)
        let savedText = L10n.t("settings.saved")
        print("settings self-check: \(settings.statusText == savedText ? "save ok" : "unexpected: \(settings.statusText)")")
        if settings.statusText != savedText { exit(7) }
        print("version self-check: \(AppVersion.display) · \(settings.versionText)")
        if AppVersion.display.isEmpty || !settings.versionText.contains(AppVersion.display) { exit(14) }
        try? FileManager.default.removeItem(at: temporary)
        exit(0)
    }

    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
}
