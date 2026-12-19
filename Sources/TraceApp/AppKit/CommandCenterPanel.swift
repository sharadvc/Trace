import AppKit
import SwiftUI

/// Translucent floating Command Center palette (`⌘⇧P`) with panel-scoped keyboard navigation.
@MainActor
final class CommandCenterPanelController: NSObject, NSWindowDelegate {
    private var panel: CommandPalettePanel?
    private let viewModel: TraceViewModel
    private let onOpenQuickSearch: @MainActor () -> Void
    private let onOpenSettings: @MainActor () -> Void
    private var keyMonitor: Any?

    let state = CommandCenterState()

    init(
        viewModel: TraceViewModel,
        onOpenQuickSearch: @escaping @MainActor () -> Void,
        onOpenSettings: @escaping @MainActor () -> Void
    ) {
        self.viewModel = viewModel
        self.onOpenQuickSearch = onOpenQuickSearch
        self.onOpenSettings = onOpenSettings
        super.init()
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show(initialQuery: String = "") {
        if panel == nil {
            createPanel()
        }
        guard let panel else { return }

        state.query = initialQuery
        state.refresh(
            viewModel: viewModel,
            onOpenQuickSearch: onOpenQuickSearch,
            onOpenSettings: onOpenSettings
        )
        state.focusTrigger += 1
        positionOnActiveWindowOrScreen(panel)

        NSApp.activate(ignoringOtherApps: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.13
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        installKeyMonitor()
    }

    func hide() {
        removeKeyMonitor()
        panel?.orderOut(nil)
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible, NSApp.keyWindow === panel else {
                return event
            }

            switch event.keyCode {
            case 126: // Up arrow
                self.state.moveSelection(by: -1)
                return nil
            case 125: // Down arrow
                self.state.moveSelection(by: 1)
                return nil
            case 53: // Escape
                self.hide()
                return nil
            case 36: // Return
                if let item = self.state.selectedItem {
                    self.hide()
                    item.action()
                }
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func createPanel() {
        let contentRect = NSRect(x: 0, y: 0, width: 640, height: 450)
        let p = CommandPalettePanel(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.isMovableByWindowBackground = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.standardWindowButton(.closeButton)?.isHidden = true
        p.standardWindowButton(.miniaturizeButton)?.isHidden = true
        p.standardWindowButton(.zoomButton)?.isHidden = true
        p.delegate = self

        let visualEffect = NSVisualEffectView(frame: contentRect)
        visualEffect.material = .popover
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 15
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 1
        visualEffect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.38).cgColor

        let hosting = NSHostingView(
            rootView: CommandCenterView(
                state: state,
                viewModel: viewModel,
                onOpenQuickSearch: onOpenQuickSearch,
                onOpenSettings: onOpenSettings,
                onDismiss: { [weak self] in self?.hide() }
            )
        )
        hosting.translatesAutoresizingMaskIntoConstraints = false
        visualEffect.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: visualEffect.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: visualEffect.bottomAnchor)
        ])

        p.contentView = visualEffect
        self.panel = p
    }

    private func positionOnActiveWindowOrScreen(_ panel: NSPanel) {
        if let mainWin = NSApp.windows.first(where: { !($0 is NSPanel) && $0.isVisible }) {
            let wf = mainWin.frame
            let x = wf.midX - panel.frame.width / 2
            let y = wf.maxY - panel.frame.height - 90
            panel.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
            return
        }
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else {
            panel.center()
            return
        }
        let x = visibleFrame.midX - panel.frame.width / 2
        let y = visibleFrame.maxY - panel.frame.height - visibleFrame.height * 0.14
        panel.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }
}

@MainActor
@Observable
final class CommandCenterState {
    var query: String = ""
    var sections: [CommandSection] = []
    var selectedCommandId: String? = nil
    var focusTrigger: Int = 0

    private var allCommands: [CommandItem] = []

    var flatItems: [CommandItem] {
        sections.flatMap(\.items)
    }

    var selectedItem: CommandItem? {
        let flat = flatItems
        if let id = selectedCommandId, let match = flat.first(where: { $0.id == id }) {
            return match
        }
        return flat.first
    }

    func refresh(
        viewModel: TraceViewModel,
        onOpenQuickSearch: @escaping @MainActor () -> Void,
        onOpenSettings: @escaping @MainActor () -> Void
    ) {
        allCommands = CommandCenterEngine.buildCommands(
            viewModel: viewModel,
            onOpenQuickSearch: onOpenQuickSearch,
            onOpenSettings: onOpenSettings
        )
        applyFilter()
    }

    func applyFilter() {
        sections = CommandCenterEngine.filter(commands: allCommands, query: query)
        let flat = flatItems
        if let id = selectedCommandId, !flat.contains(where: { $0.id == id }) {
            selectedCommandId = flat.first?.id
        } else if selectedCommandId == nil {
            selectedCommandId = flat.first?.id
        }
    }

    func moveSelection(by delta: Int) {
        let flat = flatItems
        guard !flat.isEmpty else { return }
        let idx = flat.firstIndex(where: { $0.id == selectedCommandId }) ?? 0
        let next = max(0, min(flat.count - 1, idx + delta))
        selectedCommandId = flat[next].id
    }
}

private final class CommandPalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }
}
