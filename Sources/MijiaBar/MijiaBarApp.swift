import AppKit
import Combine
import SwiftUI

final class FloatingGlassPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@main
final class MijiaBarAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panel: FloatingGlassPanel!
    private var hostingView: NSHostingView<PopoverRootView>!
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var cancellables: Set<AnyCancellable> = []

    @MainActor private lazy var store = MijiaStore()

    static func main() {
        let app = NSApplication.shared
        let delegate = MijiaBarAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupFloatingPanel()
        setupMonitors()
        observeLayoutChanges()
        store.bootstrap()
    }

    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
        }
        store.shutdown()
    }

    @MainActor
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        if let image = NSImage(systemSymbolName: "house.fill", accessibilityDescription: "MijiaBar") {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            let styled = image.withSymbolConfiguration(config) ?? image
            styled.isTemplate = true
            button.image = styled
        } else {
            button.title = "米家"
        }
        button.toolTip = "MijiaBar · 点击控制米家设备"
        button.target = self
        button.action = #selector(onStatusBarClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    @MainActor
    private func setupFloatingPanel() {
        let rootView = PopoverRootView(store: store) {
            NSApp.terminate(nil)
        }
        hostingView = NSHostingView(rootView: rootView)
        hostingView.translatesAutoresizingMaskIntoConstraints = false

        let initialSize = hostingView.fittingSize
        panel = FloatingGlassPanel(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 392, height: max(180, initialSize.height))),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.contentView = hostingView
    }

    @MainActor
    private func setupMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.panel.isVisible, !self.store.isPinned else { return }
                let mouseLocation = NSEvent.mouseLocation
                if self.panel.frame.contains(mouseLocation) {
                    return
                }
                if let button = self.statusItem.button, let btnWindow = button.window {
                    let rectInScreen = btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
                    if rectInScreen.contains(mouseLocation) {
                        return
                    }
                }
                self.hidePanel()
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53, let self, self.panel.isVisible {
                if self.store.activeDetailDevice != nil {
                    self.store.closeDeviceDetail()
                } else {
                    self.hidePanel()
                }
                return nil
            }
            return event
        }
    }

    @MainActor
    @objc private func onStatusBarClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            togglePanel()
            return
        }
        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePanel()
        }
    }

    @MainActor
    private func togglePanel() {
        if panel.isVisible {
            hidePanel()
        } else {
            showPanelNearStatusItem()
        }
    }

    @MainActor
    private func observeLayoutChanges() {
        let baseStream = store.$viewState
            .combineLatest(store.$selectedTab, store.$devices)
            .map { _ in () }

        let detailStream = store.$activeDetailDevice
            .combineLatest(store.$activeDetailData, store.$isDetailLoading)
            .map { _ in () }

        baseStream
            .merge(with: detailStream)
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                guard let self, self.panel.isVisible else { return }
                DispatchQueue.main.async {
                    self.updatePanelFramePreservingTop()
                }
            }
            .store(in: &cancellables)
    }

    @MainActor
    private func updatePanelFramePreservingTop() {
        hostingView.layoutSubtreeIfNeeded()
        let fitting = hostingView.fittingSize
        let panelWidth: CGFloat = 392
        let panelHeight = min(560, max(180, fitting.height))
        var frame = panel.frame
        let topY = frame.maxY
        frame.size = NSSize(width: panelWidth, height: panelHeight)
        frame.origin.y = max(8, topY - panelHeight)
        panel.setFrame(frame, display: true, animate: true)
    }

    @MainActor
    private func showPanelNearStatusItem() {
        hostingView.layoutSubtreeIfNeeded()
        let fitting = hostingView.fittingSize
        let panelWidth: CGFloat = 392
        let panelHeight = min(560, max(180, fitting.height))

        var origin = NSPoint(x: 100, y: 100)
        if let button = statusItem.button, let btnWindow = button.window {
            let btnRect = btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
            let screenFrame = (btnWindow.screen ?? NSScreen.main)?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

            var x = btnRect.midX - panelWidth / 2
            x = max(screenFrame.minX + 8, min(x, screenFrame.maxX - panelWidth - 8))
            var y = btnRect.minY - panelHeight - 6
            y = max(screenFrame.minY + 8, y)
            origin = NSPoint(x: x, y: y)
        }

        panel.setFrame(NSRect(origin: origin, size: NSSize(width: panelWidth, height: panelHeight)), display: true)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        store.setPanelVisible(true)
    }

    @MainActor
    private func hidePanel() {
        panel.orderOut(nil)
        store.setPanelVisible(false)
    }

    @MainActor
    private func showContextMenu() {
        let menu = NSMenu()
        let showItem = NSMenuItem(title: panel.isVisible ? "隐藏控制面板" : "打开控制面板", action: #selector(menuTogglePanel), keyEquivalent: "")
        showItem.target = self
        menu.addItem(showItem)

        let refreshItem = NSMenuItem(title: "刷新设备", action: #selector(menuRefresh), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let pinItem = NSMenuItem(title: store.isPinned ? "取消置顶浮窗" : "置顶浮窗", action: #selector(menuTogglePin), keyEquivalent: "")
        pinItem.target = self
        menu.addItem(pinItem)

        menu.addItem(.separator())

        let logoutItem = NSMenuItem(title: "退出登录", action: #selector(menuLogout), keyEquivalent: "")
        logoutItem.target = self
        menu.addItem(logoutItem)

        let quitItem = NSMenuItem(title: "退出 MijiaBar", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @MainActor @objc private func menuTogglePanel() { togglePanel() }
    @MainActor @objc private func menuRefresh() { Task { await store.loadDevicesAndScenes() } }
    @MainActor @objc private func menuTogglePin() { store.isPinned.toggle() }
    @MainActor @objc private func menuLogout() { store.logout() }
    @MainActor @objc private func menuQuit() { NSApp.terminate(nil) }
}
