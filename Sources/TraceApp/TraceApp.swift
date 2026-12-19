import AppKit
import SwiftUI
import TraceCore

@main
struct TraceApplication: App {
    @NSApplicationDelegateAdaptor(TraceAppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Trace", id: "main") {
            MainWindowView(
                viewModel: appDelegate.viewModel,
                onOpenQuickSearch: {
                    appDelegate.toggleQuickSearch()
                },
                onOpenCommandCenter: {
                    appDelegate.toggleCommandCenter()
                }
            )
        }
        .defaultSize(width: 1280, height: 780)
        .windowToolbarStyle(.unified(showsTitle: true))
        .handlesExternalEvents(matching: ["*"])
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Folder to Index…") {
                    appDelegate.viewModel.addFolderViaPanel()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("Re-scan All Folders") {
                    appDelegate.viewModel.rescanAll()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Divider()

                Button("Export Visible Results as CSV…") {
                    appDelegate.viewModel.exportRecords(appDelegate.viewModel.results, format: .csv)
                }
                .disabled(appDelegate.viewModel.results.isEmpty)

                Button("Export Visible Results as JSON…") {
                    appDelegate.viewModel.exportRecords(appDelegate.viewModel.results, format: .json)
                }
                .disabled(appDelegate.viewModel.results.isEmpty)
            }

            CommandMenu("Search") {
                Button("Command Center…") {
                    appDelegate.toggleCommandCenter()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Button("Focus Search Field") {
                    appDelegate.viewModel.isSearchFieldFocused = true
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Find…") {
                    appDelegate.viewModel.isSearchFieldFocused = true
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("Toggle Global Quick Search") {
                    appDelegate.toggleQuickSearch()
                }
                .keyboardShortcut(.space, modifiers: [.command, .shift])

                Divider()

                Button("Timeline") { appDelegate.viewModel.selection = .timeline }
                    .keyboardShortcut("1", modifiers: .command)
                Button("All Downloads") { appDelegate.viewModel.selection = .allDownloads }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Last 7 Days") { appDelegate.viewModel.selection = .recentWeek }
                    .keyboardShortcut("3", modifiers: .command)
                Button("Missing Files") { appDelegate.viewModel.selection = .missingFiles }
                    .keyboardShortcut("4", modifiers: .command)
                Button("Unknown Origin") { appDelegate.viewModel.selection = .unknownOrigin }
                    .keyboardShortcut("5", modifiers: .command)
                Button("Moved & Renamed") { appDelegate.viewModel.selection = .movedOrRenamed }
                    .keyboardShortcut("6", modifiers: .command)
            }

            CommandMenu("File Actions") {
                Button("Quick Look") {
                    if let rec = appDelegate.viewModel.selectedRecord {
                        appDelegate.viewModel.quickLook(rec)
                    }
                }
                .keyboardShortcut("y", modifiers: .command)
                .disabled(appDelegate.viewModel.selectedRecord?.status != .present)

                Button("Open File") {
                    if let rec = appDelegate.viewModel.selectedRecord {
                        appDelegate.viewModel.openFile(rec)
                    }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(appDelegate.viewModel.selectedRecord?.status != .present)

                Button("Reveal in Finder") {
                    if appDelegate.viewModel.selectedRecords.count > 1 {
                        appDelegate.viewModel.revealSelectedInFinder()
                    } else if let rec = appDelegate.viewModel.selectedRecord {
                        appDelegate.viewModel.revealInFinder(rec)
                    }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(appDelegate.viewModel.selectedRecord == nil)

                Divider()

                Button("Copy Source URL") {
                    if appDelegate.viewModel.selectedRecords.count > 1 {
                        appDelegate.viewModel.copySelectedSourceURLs()
                    } else if let rec = appDelegate.viewModel.selectedRecord {
                        appDelegate.viewModel.copySourceURL(rec)
                    }
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(appDelegate.viewModel.selectedRecord?.primaryCopyableURL == nil && appDelegate.viewModel.selectedRecords.count <= 1)

                Button("Copy Full Provenance Summary") {
                    if let rec = appDelegate.viewModel.selectedRecord {
                        appDelegate.viewModel.copyProvenanceSummary(rec)
                    }
                }
                .disabled(appDelegate.viewModel.selectedRecord == nil)

                Button("Reopen Original Webpage") {
                    if let rec = appDelegate.viewModel.selectedRecord {
                        appDelegate.viewModel.reopenOriginalWebpage(rec)
                    }
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(appDelegate.viewModel.selectedRecord?.reopenableWebpageURL == nil)

                Divider()

                Button("Select All Visible") {
                    appDelegate.viewModel.selectAllVisible()
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(appDelegate.viewModel.results.isEmpty)

                Button(appDelegate.viewModel.showInspector ? "Hide Origin Inspector" : "Show Origin Inspector") {
                    withAnimation(.easeOut(duration: 0.16)) {
                        appDelegate.viewModel.showInspector.toggle()
                    }
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
            }
        }

        Settings {
            SettingsView(viewModel: appDelegate.viewModel)
        }
    }
}

@MainActor
final class TraceAppDelegate: NSObject, NSApplicationDelegate {
    let viewModel = TraceViewModel()
    private let hotKeyManager = GlobalHotKeyManager()
    private var quickSearchController: QuickSearchPanelController?
    private var commandCenterController: CommandCenterPanelController?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        viewModel.themeManager.applyAppearance()

        commandCenterController = CommandCenterPanelController(
            viewModel: viewModel,
            onOpenQuickSearch: { [weak self] in
                self?.toggleQuickSearch()
            },
            onOpenSettings: { [weak self] in
                self?.openSettingsWindow()
            }
        )

        quickSearchController = QuickSearchPanelController(
            viewModel: viewModel,
            onSwitchToCommandCenter: { [weak self] initialQuery in
                self?.commandCenterController?.show(initialQuery: initialQuery)
            }
        )

        setupStatusBarItem()

        viewModel.onHotKeyPreferenceChanged = { [weak self] enabled in
            self?.applyHotKeyPreference(enabled: enabled)
        }
        applyHotKeyPreference(enabled: viewModel.globalHotKeyEnabled)

        Task {
            await viewModel.start()
        }

        // Enforce a spacious minimum window size cleanly at the NSWindow level (prevents SwiftUI overflow clipping)
        DispatchQueue.main.async {
            for window in NSApp.windows where !(window is NSPanel) {
                window.minSize = NSSize(width: 960, height: 600)
                if window.frame.width < 1180 {
                    var frame = window.frame
                    let targetW: CGFloat = 1280
                    let targetH: CGFloat = max(frame.height, 760)
                    frame.origin.x -= (targetW - frame.width) / 2
                    frame.origin.y -= (targetH - frame.height) / 2
                    frame.size = NSSize(width: targetW, height: targetH)
                    window.setFrame(frame, display: true, animate: false)
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager.unregister()
        let vm = viewModel
        Task {
            await vm.shutdown()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NSApp.windows.first(where: { !($0 is NSPanel) })?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme?.lowercased() == "trace" {
                if (url.host ?? "").lowercased() == "command" {
                    toggleCommandCenter()
                } else {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.windows.first(where: { !($0 is NSPanel) })?.makeKeyAndOrderFront(nil)
                    viewModel.handleDeepLink(url)
                }
            }
        }
    }

    func toggleQuickSearch() {
        commandCenterController?.hide()
        quickSearchController?.toggle()
    }

    func toggleCommandCenter() {
        quickSearchController?.hide()
        commandCenterController?.toggle()
    }

    func openSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    private func applyHotKeyPreference(enabled: Bool) {
        if enabled {
            hotKeyManager.registerDefaultHotKey { [weak self] in
                self?.toggleQuickSearch()
            }
        } else {
            hotKeyManager.unregister()
        }
    }

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "sparkle.magnifyingglass", accessibilityDescription: "Trace")
            button.image?.isTemplate = true
        }

        let menu = NSMenu()
        let quickItem = NSMenuItem(title: "Quick Search (⌘⇧Space)", action: #selector(menuQuickSearch), keyEquivalent: "")
        quickItem.target = self
        menu.addItem(quickItem)

        let cmdItem = NSMenuItem(title: "Command Center (⌘⇧P)", action: #selector(menuCommandCenter), keyEquivalent: "")
        cmdItem.target = self
        menu.addItem(cmdItem)

        let openItem = NSMenuItem(title: "Open Trace Window", action: #selector(menuOpenMainWindow), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(.separator())

        let rescanItem = NSMenuItem(title: "Re-scan Indexed Folders", action: #selector(menuRescan), keyEquivalent: "")
        rescanItem.target = self
        menu.addItem(rescanItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Trace", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    @objc private func menuQuickSearch() {
        toggleQuickSearch()
    }

    @objc private func menuCommandCenter() {
        toggleCommandCenter()
    }

    @objc private func menuOpenMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where !(window is NSPanel) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func menuRescan() {
        viewModel.rescanAll()
    }
}
