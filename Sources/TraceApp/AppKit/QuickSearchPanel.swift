import AppKit
import Quartz
import SwiftUI

/// Spotlight-inspired translucent floating panel for instant global origin search.
/// Installs a strictly panel-scoped local key monitor while visible so Up/Down/Esc/⌘-actions
/// work reliably even while typing in the search field.
@MainActor
final class QuickSearchPanelController: NSObject, NSWindowDelegate {
    private var panel: FloatingSearchPanel?
    private let viewModel: TraceViewModel
    private let onSwitchToCommandCenter: (String) -> Void
    private var keyMonitor: Any?

    init(viewModel: TraceViewModel, onSwitchToCommandCenter: @escaping (String) -> Void) {
        self.viewModel = viewModel
        self.onSwitchToCommandCenter = onSwitchToCommandCenter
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

    func show() {
        if panel == nil {
            createPanel()
        }
        guard let panel else { return }

        viewModel.prepareQuickSearch()
        positionOnActiveScreen(panel)

        NSApp.activate(ignoringOtherApps: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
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
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            switch event.keyCode {
            case 126: // Up arrow
                self.viewModel.moveSelection(by: -1, inQuickSearch: true)
                return nil
            case 125: // Down arrow
                self.viewModel.moveSelection(by: 1, inQuickSearch: true)
                return nil
            case 53: // Escape
                self.hide()
                return nil
            case 36: // Return
                if let rec = self.viewModel.quickSearchSelectedRecord {
                    if flags.contains(.command) {
                        self.viewModel.revealInFinder(rec)
                    } else {
                        self.viewModel.openFile(rec)
                    }
                    self.hide()
                    return nil
                }
            default:
                break
            }

            if flags == .command, let ch = event.charactersIgnoringModifiers?.lowercased() {
                if ch == "r", let rec = self.viewModel.quickSearchSelectedRecord {
                    self.viewModel.revealInFinder(rec)
                    self.hide()
                    return nil
                }
                if ch == "y", let rec = self.viewModel.quickSearchSelectedRecord {
                    self.viewModel.quickLook(rec)
                    return nil
                }
            } else if flags == [.command, .shift], let ch = event.charactersIgnoringModifiers?.lowercased() {
                if ch == "c", let rec = self.viewModel.quickSearchSelectedRecord {
                    self.viewModel.copySourceURL(rec)
                    return nil
                }
                if ch == "o", let rec = self.viewModel.quickSearchSelectedRecord {
                    self.viewModel.reopenOriginalWebpage(rec)
                    self.hide()
                    return nil
                }
            }

            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func createPanel() {
        let contentRect = NSRect(x: 0, y: 0, width: 760, height: 500)
        let p = FloatingSearchPanel(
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
        visualEffect.layer?.cornerRadius = 16
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 1
        visualEffect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor

        let hosting = NSHostingView(
            rootView: QuickSearchView(
                viewModel: viewModel,
                onDismiss: { [weak self] in self?.hide() },
                onSwitchToCommandCenter: { [weak self] initialQuery in
                    self?.hide()
                    self?.onSwitchToCommandCenter(initialQuery)
                }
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

    private func positionOnActiveScreen(_ panel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else {
            panel.center()
            return
        }
        let x = visibleFrame.midX - panel.frame.width / 2
        let y = visibleFrame.maxY - panel.frame.height - visibleFrame.height * 0.13
        panel.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
    }

    func windowDidResignKey(_ notification: Notification) {
        if let ql = QLPreviewPanel.shared(), ql.isVisible {
            return
        }
        hide()
    }
}

private final class FloatingSearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }
}
