import SwiftUI

struct PopoverRootView: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var store: MijiaStore
    let onQuit: () -> Void

    @State private var showMoreMenu = false
    @State private var isEditingOrder = false
    @State private var dropTargetDid: String? = nil
    @State private var showHomeMenu = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    private var onlineCount: Int {
        store.scopedDevices.filter(\.online).count
    }

    var body: some View {
        ZStack {
            VStack(spacing: 12) {
                if let detailDevice = store.activeDetailDevice {
                    DeviceDetailSheet(device: detailDevice, store: store)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else if store.route == .mijia {
                    VStack(spacing: 12) {
                        mijiaHeaderBar

                        switch store.viewState {
                        case .loading(let message):
                            loadingView(message)
                        case .loggedOut:
                            LoginQRView(store: store)
                        case .error(let message):
                            errorView(message)
                        case .ready:
                            mijiaReadyContent
                        }
                    }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                } else {
                    VStack(spacing: 12) {
                        hubHeaderBar
                        HubHomeView(store: store)
                    }
                    .transition(.move(edge: .leading).combined(with: .opacity))
                }
            }
            .padding(16)
            .frame(width: 384)
            .frame(minHeight: (showMoreMenu || showHomeMenu) ? 292 : 0, alignment: .top)
            .liquidGlassPanel(cornerRadius: 20)

            // Click-outside dismissal layer for custom glass menus
            if showMoreMenu || showHomeMenu {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.14)) {
                            showMoreMenu = false
                            showHomeMenu = false
                        }
                    }
            }

            // Custom Liquid Glass More Menu (Hub level)
            if showMoreMenu && store.route == .hub && store.activeDetailDevice == nil {
                VStack {
                    HStack {
                        Spacer()
                        moreGlassMenu
                    }
                    Spacer()
                }
                .padding(.top, 52)
                .padding(.trailing, 16)
                .transition(.scale(scale: 0.94, anchor: .topTrailing).combined(with: .opacity))
            }

            // Custom Liquid Glass Home Menu (Mijia level)
            if showHomeMenu && store.route == .mijia && store.activeDetailDevice == nil {
                VStack {
                    HStack {
                        homeGlassMenu
                        Spacer()
                    }
                    Spacer()
                }
                .padding(.top, 52)
                .padding(.leading, 134)
                .transition(.scale(scale: 0.94, anchor: .topLeading).combined(with: .opacity))
            }

            // Floating toast banner
            if let toast = store.toast {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Circle()
                            .fill(toast.isError ? GlassPalette.statusError : GlassPalette.statusOnline)
                            .frame(width: 6, height: 6)
                        Text(toast.text)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(GlassPalette.primaryText(scheme))
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frostedGlassCard(cornerRadius: 99, active: true)
                    .padding(.bottom, 12)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: store.route)
        .animation(.easeInOut(duration: 0.18), value: store.activeDetailDevice?.did)
        .animation(.easeOut(duration: 0.16), value: store.toast?.id)
        .onChange(of: showMoreMenu) { _, _ in
            NotificationCenter.default.post(name: Notification.Name("HomePulsePanelResize"), object: nil)
        }
        .onChange(of: showHomeMenu) { _, _ in
            NotificationCenter.default.post(name: Notification.Name("HomePulsePanelResize"), object: nil)
        }
        .onChange(of: store.route) { _, _ in
            showMoreMenu = false
            showHomeMenu = false
        }
        .onChange(of: store.activeDetailDevice?.did) { _, newVal in
            if newVal != nil {
                showMoreMenu = false
                showHomeMenu = false
            }
        }
    }

    // MARK: - Level 1 Hub Header

    private var hubHeaderBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(GlassPalette.accent(scheme).opacity(scheme == .dark ? 0.24 : 0.14))
                        .frame(width: 28, height: 28)
                    Image(systemName: "house.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(GlassPalette.accent(scheme))
                }

                Text("HomePulse")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(GlassPalette.primaryText(scheme))
            }

            Spacer()

            Button {
                showMoreMenu = false
                Task {
                    if case .ready = store.viewState {
                        await store.loadDevicesAndScenes()
                    }
                }
            } label: {
                if store.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(GlassPalette.primaryText(scheme))
                }
            }
            .buttonStyle(GlassIconButtonStyle(size: 28))
            .help("刷新")

            Button {
                showMoreMenu = false
                store.isPinned.toggle()
            } label: {
                Image(systemName: store.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(store.isPinned ? Color.white : GlassPalette.primaryText(scheme))
            }
            .buttonStyle(GlassIconButtonStyle(size: 28, highlighted: store.isPinned))
            .help(store.isPinned ? "取消置顶" : "置顶浮窗")

            Button {
                showMoreMenu.toggle()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(showMoreMenu ? Color.white : GlassPalette.primaryText(scheme))
            }
            .buttonStyle(GlassIconButtonStyle(size: 28, highlighted: showMoreMenu))
            .help("更多")
        }
    }

    // MARK: - Level 2 Mijia Header

    private var mijiaHeaderBar: some View {
        HStack(spacing: 10) {
            Button {
                store.navigateBack()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11.5, weight: .bold))
                    Text("返回")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(GlassPalette.primaryText(scheme))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(GlassPalette.clearGlassFill(scheme))
                .clipShape(Capsule())
                .overlay {
                    Capsule().strokeBorder(
                        Color.white.opacity(scheme == .dark ? 0.14 : 0.65),
                        lineWidth: 0.8
                    )
                }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text("米家")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(GlassPalette.primaryText(scheme))
                if case .ready = store.viewState {
                    Text("\(onlineCount) 台在线")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(GlassPalette.secondaryText(scheme))
                }
            }

            if case .ready = store.viewState, store.homes.count > 1 {
                Button {
                    showHomeMenu.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(store.selectedHome)
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .bold))
                            .rotationEffect(.degrees(showHomeMenu ? 180 : 0))
                    }
                    .foregroundStyle(showHomeMenu ? Color.white : GlassPalette.secondaryText(scheme))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(showHomeMenu ? GlassPalette.accent(scheme) : GlassPalette.clearGlassFill(scheme))
                    .clipShape(Capsule())
                    .overlay {
                        Capsule().strokeBorder(
                            Color.white.opacity(showHomeMenu ? 0.35 : (scheme == .dark ? 0.12 : 0.65)),
                            lineWidth: 0.8
                        )
                    }
                }
                .buttonStyle(.plain)
            }

            Spacer()

            if case .ready = store.viewState {
                Button {
                    isEditingOrder.toggle()
                } label: {
                    Image(systemName: isEditingOrder ? "checkmark" : "pencil")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(
                            isEditingOrder ? Color.white : GlassPalette.primaryText(scheme)
                        )
                }
                .buttonStyle(GlassIconButtonStyle(size: 28, highlighted: isEditingOrder))
                .help(isEditingOrder ? "完成排序" : "编辑顺序（点箭头移动）")
            }

            if case .ready = store.viewState {
                Button {
                    showHomeMenu = false
                    Task { await store.loadDevicesAndScenes() }
                } label: {
                    if store.isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(GlassPalette.primaryText(scheme))
                    }
                }
                .buttonStyle(GlassIconButtonStyle(size: 28))
                .help("刷新米家设备")
            }
        }
    }

    // MARK: - Glass Menus

    private var moreGlassMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            VStack(alignment: .leading, spacing: 2) {
                if case .ready = store.viewState, !store.userId.isEmpty {
                    Text("米家账号 · \(store.userId)")
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(GlassPalette.secondaryText(scheme))
                }
                Text("全局呼出 · ⌥⌘M")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(GlassPalette.secondaryText(scheme))
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 6)

            Rectangle()
                .fill(GlassPalette.dividerColor(scheme))
                .frame(height: 0.5)
                .padding(.horizontal, 6)
                .padding(.bottom, 2)

            GlassMenuRow(
                title: "在程序坞显示图标",
                symbol: store.showInDock ? "checkmark.square.fill" : "dock.rectangle",
                destructive: false
            ) {
                store.showInDock.toggle()
                showMoreMenu = false
            }

            if case .ready = store.viewState {
                GlassMenuRow(
                    title: "退出米家登录",
                    symbol: "rectangle.portrait.and.arrow.right",
                    destructive: true
                ) {
                    showMoreMenu = false
                    store.logout()
                }
            }

            Rectangle()
                .fill(GlassPalette.dividerColor(scheme))
                .frame(height: 0.5)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)

            GlassMenuRow(
                title: "退出 HomePulse",
                symbol: "power",
                destructive: true
            ) {
                showMoreMenu = false
                onQuit()
            }
        }
        .padding(6)
        .frame(width: 192)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            scheme == .dark
                                ? Color(red: 32 / 255, green: 32 / 255, blue: 40 / 255).opacity(0.68)
                                : Color.white.opacity(0.76)
                        )
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [Color.white.opacity(0.24), Color.white.opacity(0.07)]
                            : [Color.white.opacity(0.95), Color.white.opacity(0.45)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        }
        .shadow(color: Color.black.opacity(scheme == .dark ? 0.36 : 0.14), radius: 18, x: 0, y: 8)
    }

    private var homeGlassMenu: some View {
        let options = [MijiaStore.allHomes] + store.homes
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(options, id: \.self) { home in
                GlassMenuRow(
                    title: home,
                    symbol: store.selectedHome == home ? "checkmark" : nil,
                    destructive: false
                ) {
                    store.selectedHome = home
                    store.selectedTab = MijiaStore.allRooms
                    showHomeMenu = false
                }
            }
        }
        .padding(6)
        .frame(width: 156)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            scheme == .dark
                                ? Color(red: 32 / 255, green: 32 / 255, blue: 40 / 255).opacity(0.68)
                                : Color.white.opacity(0.76)
                        )
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [Color.white.opacity(0.24), Color.white.opacity(0.07)]
                            : [Color.white.opacity(0.95), Color.white.opacity(0.45)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        }
        .shadow(color: Color.black.opacity(scheme == .dark ? 0.36 : 0.14), radius: 18, x: 0, y: 8)
    }

    // MARK: - Mijia Content

    @ViewBuilder
    private var mijiaReadyContent: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(store.availableTabs, id: \.self) { tab in
                    let selected = store.selectedTab == tab
                    Button {
                        store.selectedTab = tab
                    } label: {
                        Text(tab)
                            .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(
                                selected ? Color.white : GlassPalette.primaryText(scheme).opacity(0.80)
                            )
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(
                                selected
                                    ? GlassPalette.accent(scheme)
                                    : Color.clear
                            )
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .glassSegmentedTrack(cornerRadius: 99)
        }

        if store.selectedTab == MijiaStore.scenesTab {
            if store.filteredScenes.count <= 4 {
                SceneGridView(
                    scenes: store.filteredScenes,
                    busySceneIds: store.busySceneIds,
                    onRun: { store.runScene($0) },
                    favoriteIds: store.favoriteSceneIds,
                    onToggleFavorite: { store.toggleFavoriteScene($0) }
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    SceneGridView(
                        scenes: store.filteredScenes,
                        busySceneIds: store.busySceneIds,
                        onRun: { store.runScene($0) },
                        favoriteIds: store.favoriteSceneIds,
                        onToggleFavorite: { store.toggleFavoriteScene($0) }
                    )
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 360)
            }
        } else if store.filteredDevices.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "tray")
                    .font(.system(size: 24))
                    .foregroundStyle(GlassPalette.secondaryText(scheme))
                Text("当前房间暂无设备")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(GlassPalette.primaryText(scheme))
            }
            .frame(maxWidth: .infinity, minHeight: 110)
        } else {
            let columns = store.filteredDevices.count == 1
                ? [GridItem(.flexible(), spacing: 8)]
                : gridColumns

            if store.filteredDevices.count <= 6 {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(store.filteredDevices) { device in
                        DeviceCardView(
                            device: device,
                            isOn: store.powerStates[device.did],
                            metricText: store.metrics[device.did],
                            isBusy: store.busyDeviceIds.contains(device.did),
                            onToggle: { store.togglePower(for: device) },
                                onVacuumToggle: { store.vacuumToggle(for: device) },
                                vacuumState: store.vacuumStates[device.did],
                            onOpenDetail: { store.openDeviceDetail(for: device) },
                            isFavorite: store.isFavorite(device),
                            onToggleFavorite: { store.toggleFavorite(device) },
                            isEditing: isEditingOrder,
                            onMoveLeft: { store.moveDeviceBy(did: device.did, offset: -1, in: store.filteredDevices) },
                            onMoveRight: { store.moveDeviceBy(did: device.did, offset: 1, in: store.filteredDevices) }
                        )
                        .overlay {
                            if dropTargetDid == device.did {
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .strokeBorder(GlassPalette.accent(scheme), lineWidth: 2.5)
                            }
                        }
                        .dropDestination(
                            for: String.self,
                            isTargeted: Binding(
                                get: { dropTargetDid == device.did },
                                set: { targeted in
                                    if targeted {
                                        dropTargetDid = device.did
                                    } else if dropTargetDid == device.did {
                                        dropTargetDid = nil
                                    }
                                }
                            )
                        ) { items, _ in
                            dropTargetDid = nil
                            guard let dragged = items.first else { return false }
                            withAnimation(.easeInOut(duration: 0.18)) {
                                store.moveDevice(draggedDid: dragged, onto: device.did, in: store.filteredDevices)
                            }
                            return true
                        }
                    }
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(store.filteredDevices) { device in
                            DeviceCardView(
                                device: device,
                                isOn: store.powerStates[device.did],
                                metricText: store.metrics[device.did],
                                isBusy: store.busyDeviceIds.contains(device.did),
                                onToggle: { store.togglePower(for: device) },
                                onVacuumToggle: { store.vacuumToggle(for: device) },
                                vacuumState: store.vacuumStates[device.did],
                                onOpenDetail: { store.openDeviceDetail(for: device) },
                                isFavorite: store.isFavorite(device),
                                onToggleFavorite: { store.toggleFavorite(device) },
                                isEditing: isEditingOrder,
                                onMoveLeft: { store.moveDeviceBy(did: device.did, offset: -1, in: store.filteredDevices) },
                                onMoveRight: { store.moveDeviceBy(did: device.did, offset: 1, in: store.filteredDevices) }
                            )
                            .overlay {
                                if dropTargetDid == device.did {
                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .strokeBorder(GlassPalette.accent(scheme), lineWidth: 2.5)
                                }
                            }
                            .dropDestination(
                                for: String.self,
                                isTargeted: Binding(
                                    get: { dropTargetDid == device.did },
                                    set: { targeted in
                                        if targeted {
                                            dropTargetDid = device.did
                                        } else if dropTargetDid == device.did {
                                            dropTargetDid = nil
                                        }
                                    }
                                )
                            ) { items, _ in
                                dropTargetDid = nil
                                guard let dragged = items.first else { return false }
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    store.moveDevice(draggedDid: dragged, onto: device.did, in: store.filteredDevices)
                                }
                                return true
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 360)
            }
        }

        if !store.speakers.isEmpty {
            XiaoAICommandBar(store: store)
        }
    }

    private func loadingView(_ message: String) -> some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
            Text(message)
                .font(.system(size: 13.5))
                .foregroundStyle(GlassPalette.secondaryText(scheme))
        }
        .frame(maxWidth: .infinity, minHeight: 160)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 26))
                .foregroundStyle(GlassPalette.statusError)
            Text("连接米家失败")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(GlassPalette.primaryText(scheme))
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(GlassPalette.secondaryText(scheme))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            Button {
                Task { await store.checkLoginAndLoad() }
            } label: {
                Text("重试")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 7)
                    .background(GlassPalette.accent(scheme))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
    }
}

private struct GlassMenuRow: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let symbol: String?
    let destructive: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 16)
                } else {
                    Color.clear.frame(width: 16, height: 12)
                }
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
            }
            .foregroundStyle(
                destructive
                    ? GlassPalette.statusError
                    : GlassPalette.primaryText(scheme)
            )
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isHovered
                            ? (destructive
                                ? GlassPalette.statusError.opacity(0.14)
                                : GlassPalette.accent(scheme).opacity(scheme == .dark ? 0.28 : 0.12))
                            : Color.clear
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

