import AppKit
import Carbon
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
    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?
    private var cancellables: Set<AnyCancellable> = []

    @MainActor private lazy var store = MijiaStore()

    static func main() {
        let app = NSApplication.shared
        let delegate = MijiaBarAppDelegate()
        app.delegate = delegate
        let showInDock = UserDefaults.standard.bool(forKey: "showInDock")
        app.setActivationPolicy(showInDock ? .regular : .accessory)
        app.run()
    }

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupFloatingPanel()
        setupMonitors()
        registerGlobalHotKey()
        observeLayoutChanges()

        store.onDockVisibilityChanged = { [weak self] show in
            _ = self
            NSApp.setActivationPolicy(show ? .regular : .accessory)
            if show {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        store.onOpenPanelRequested = { [weak self] in
            self?.showPanelNearStatusItem()
        }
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
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let hotKeyHandler {
            RemoveEventHandler(hotKeyHandler)
        }
        store.shutdown()
    }

    @MainActor
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isVisible {
            showPanelNearStatusItem()
        }
        return true
    }

    @MainActor
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            store.handleDeepLink(url)
        }
    }

    @MainActor
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        if let image = NSImage(systemSymbolName: "house.fill", accessibilityDescription: "HomePulse") {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            let styled = image.withSymbolConfiguration(config) ?? image
            styled.isTemplate = true
            button.image = styled
        } else {
            button.title = "HP"
        }
        button.toolTip = "HomePulse · 米家 & 随身WiFi 监控 (⌥⌘M)"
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
            contentRect: NSRect(origin: .zero, size: NSSize(width: 384, height: max(120, initialSize.height))),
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
        NotificationCenter.default.addObserver(
            forName: Notification.Name("HomePulsePanelResize"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.panel.isVisible else { return }
            DispatchQueue.main.async {
                self.updatePanelFramePreservingTop(animated: false)
            }
        }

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
                if self.store.activeDetailDevice != nil || self.store.route != .hub {
                    self.store.navigateBack()
                } else {
                    self.hidePanel()
                }
                return nil
            }
            return event
        }
    }

    @MainActor
    private func registerGlobalHotKey() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let delegate = Unmanaged<MijiaBarAppDelegate>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    delegate.togglePanel()
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &hotKeyHandler
        )
        guard status == noErr else { return }

        let hotKeyID = EventHotKeyID(signature: 0x4D4A4252, id: 1) // 'MJBR'
        RegisterEventHotKey(
            UInt32(kVK_ANSI_M),
            UInt32(optionKey | cmdKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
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
            .combineLatest(store.$selectedTab, store.$devices, store.$route)
            .map { _ in () }

        let detailStream = store.$activeDetailDevice
            .combineLatest(store.$activeDetailData, store.$isDetailLoading)
            .map { _ in () }

        let wifiStream = store.$wifiSnapshot
            .removeDuplicates { $0?.router.connected == $1?.router.connected && ($0 != nil) == ($1 != nil) }
            .map { _ in () }
            .merge(with: store.$wifiLayoutTick.map { _ in () })

        baseStream
            .merge(with: detailStream)
            .merge(with: wifiStream)
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                guard let self, self.panel.isVisible else { return }
                DispatchQueue.main.async {
                    self.updatePanelFramePreservingTop()
                }
            }
            .store(in: &cancellables)

        store.$wifiSnapshot
            .combineLatest(store.$devices)
            .receive(on: RunLoop.main)
            .sink { [weak self] snap, devices in
                guard let self, let button = self.statusItem.button else { return }
                var parts: [String] = ["HomePulse"]
                if let snap {
                    if snap.router.connected {
                        parts.append(String(format: "%@%@ ↓%.1fM", snap.router.carrier.short, snap.router.networkType, snap.router.rxMbps))
                    }
                    parts.append(String(format: "%.1f/%.0fG", snap.cycle.estimatedUsedGb, snap.cycle.totalGb))
                }
                let online = devices.filter(\.online).count
                if online > 0 {
                    parts.append("米家\(online)台在线")
                }
                button.toolTip = parts.joined(separator: " · ") + " (⌥⌘M)"
            }
            .store(in: &cancellables)
    }

    @MainActor
    private func updatePanelFramePreservingTop(animated: Bool = true) {
        hostingView.layoutSubtreeIfNeeded()
        let fitting = hostingView.fittingSize
        let panelWidth: CGFloat = 384
        let panelHeight = min(660, max(120, fitting.height))
        var frame = panel.frame
        let topY = frame.maxY
        frame.size = NSSize(width: panelWidth, height: panelHeight)
        frame.origin.y = max(8, topY - panelHeight)
        panel.setFrame(frame, display: true, animate: animated)
    }

    @MainActor
    private func showPanelNearStatusItem() {
        hostingView.setFrameSize(NSSize(width: 384, height: hostingView.frame.height))
        hostingView.layoutSubtreeIfNeeded()
        let fitting = hostingView.fittingSize
        let panelWidth: CGFloat = 384
        let panelHeight = min(660, max(120, fitting.height))

        let mouseScreen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        let fallbackScreen = mouseScreen ?? NSScreen.main ?? NSScreen.screens.first
        let fallbackFrame = fallbackScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var origin = NSPoint(
            x: fallbackFrame.maxX - panelWidth - 12,
            y: fallbackFrame.maxY - panelHeight - 8
        )

        if let button = statusItem.button,
           let btnWindow = button.window,
           let btnScreen = btnWindow.screen {
            let btnRect = btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
            let screenFrame = btnScreen.visibleFrame
            let notchObscured: Bool
            if let rightArea = btnScreen.auxiliaryTopRightArea {
                notchObscured = btnRect.minX < rightArea.minX - 4
            } else {
                notchObscured = false
            }
            let onActiveScreen = (mouseScreen == nil || mouseScreen == btnScreen)

            if onActiveScreen && !notchObscured && btnRect.width > 0 {
                var x = btnRect.midX - panelWidth / 2
                x = max(screenFrame.minX + 8, min(x, screenFrame.maxX - panelWidth - 8))
                let y = max(screenFrame.minY + 8, btnRect.minY - panelHeight - 6)
                origin = NSPoint(x: x, y: y)
            }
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
        let showItem = NSMenuItem(
            title: panel.isVisible ? "隐藏控制面板 (⌥⌘M)" : "打开控制面板 (⌥⌘M)",
            action: #selector(menuTogglePanel),
            keyEquivalent: ""
        )
        showItem.target = self
        menu.addItem(showItem)

        let mijiaItem = NSMenuItem(title: "米家", action: #selector(menuOpenMijia), keyEquivalent: "")
        mijiaItem.target = self
        menu.addItem(mijiaItem)

        let refreshItem = NSMenuItem(title: "刷新全部", action: #selector(menuRefresh), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let pinItem = NSMenuItem(title: store.isPinned ? "取消置顶浮窗" : "置顶浮窗", action: #selector(menuTogglePin), keyEquivalent: "")
        pinItem.target = self
        menu.addItem(pinItem)

        let dockItem = NSMenuItem(
            title: store.showInDock ? "从程序坞隐藏图标" : "在程序坞显示图标",
            action: #selector(menuToggleDock),
            keyEquivalent: ""
        )
        dockItem.target = self
        menu.addItem(dockItem)

        menu.addItem(.separator())

        let logoutItem = NSMenuItem(title: "退出登录", action: #selector(menuLogout), keyEquivalent: "")
        logoutItem.target = self
        menu.addItem(logoutItem)

        let quitItem = NSMenuItem(title: "退出 HomePulse", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @MainActor @objc private func menuTogglePanel() { togglePanel() }
    @MainActor @objc private func menuOpenWifi() {
        store.openRoute(.wifi)
        if !panel.isVisible {
            showPanelNearStatusItem()
        }
    }
    @MainActor @objc private func menuOpenMijia() {
        store.openRoute(.mijia)
        if !panel.isVisible {
            showPanelNearStatusItem()
        }
    }
    @MainActor @objc private func menuRefresh() {
        Task {
            await store.refreshWifiStatus()
            await store.loadDevicesAndScenes()
        }
    }
    @MainActor @objc private func menuTogglePin() { store.isPinned.toggle() }
    @MainActor @objc private func menuToggleDock() { store.showInDock.toggle() }
    @MainActor @objc private func menuLogout() { store.logout() }
    @MainActor @objc private func menuQuit() { NSApp.terminate(nil) }
}
