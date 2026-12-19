import SwiftUI

struct HubHomeView: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var store: MijiaStore
    @State private var isEditingFavorites = false

    var body: some View {
        VStack(spacing: 10) {
            MijiaHubCard(
                viewState: store.viewState,
                onlineCount: store.devices.filter(\.online).count,
                totalCount: store.devices.count,
                onOpen: { store.openRoute(.mijia) }
            )

            if !store.favoriteDevices.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.yellow)
                        Text("常用设备")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(GlassPalette.secondaryText(scheme))
                        Spacer()
                        Button {
                            isEditingFavorites.toggle()
                        } label: {
                            Image(systemName: isEditingFavorites ? "checkmark" : "pencil")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(
                                    isEditingFavorites
                                        ? Color.white
                                        : GlassPalette.secondaryText(scheme)
                                )
                                .padding(5)
                                .background(
                                    isEditingFavorites
                                        ? GlassPalette.accent(scheme)
                                        : GlassPalette.clearGlassFill(scheme)
                                )
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(isEditingFavorites ? "完成排序" : "编辑常用设备顺序")
                    }

                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8)
                            ],
                            spacing: 8
                        ) {
                            ForEach(store.favoriteDevices) { device in
                                DeviceCardView(
                                    device: device,
                                    isOn: store.powerStates[device.did],
                                    metricText: store.metrics[device.did],
                                    isBusy: store.busyDeviceIds.contains(device.did),
                                    onToggle: { store.togglePower(for: device) },
                                    onOpenDetail: {
                                        store.openRoute(.mijia)
                                        store.openDeviceDetail(for: device)
                                    },
                                    isFavorite: true,
                                    onToggleFavorite: { store.toggleFavorite(device) },
                                    isEditing: isEditingFavorites,
                                    onMoveLeft: {
                                        store.moveDeviceBy(
                                            did: device.did, offset: -1,
                                            in: store.favoriteDevices
                                        )
                                    },
                                    onMoveRight: {
                                        store.moveDeviceBy(
                                            did: device.did, offset: 1,
                                            in: store.favoriteDevices
                                        )
                                    }
                                )
                                .dropDestination(for: String.self) { items, _ in
                                    guard let dragged = items.first else { return false }
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        store.moveDevice(
                                            draggedDid: dragged,
                                            onto: device.did,
                                            in: store.favoriteDevices
                                        )
                                    }
                                    return true
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(maxHeight: 300)
                }
            }
        }
    }
}

private struct WifiHubCard: View {
    @Environment(\.colorScheme) private var scheme
    let snapshot: WifiSnapshot?
    let onOpen: () -> Void

    @State private var isHovered = false

    private var statusColor: Color {
        guard let snap = snapshot else { return GlassPalette.statusOffline }
        if !snap.router.connected { return GlassPalette.statusOffline }
        if snap.throttle.state == "throttled" { return GlassPalette.statusWarning }
        return GlassPalette.statusOnline
    }

    private var barColor: Color {
        guard let snap = snapshot else { return GlassPalette.statusOnline }
        return GlassPalette.usageColor(for: snap.cycle.usedPct)
    }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(GlassPalette.accent(scheme).opacity(scheme == .dark ? 0.22 : 0.12))
                            .frame(width: 38, height: 38)
                        Image(systemName: "wifi")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(GlassPalette.accent(scheme))
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("中兴 F50 Pro")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(GlassPalette.primaryText(scheme))

                        HStack(spacing: 5) {
                            Circle()
                                .fill(statusColor)
                                .frame(width: 6, height: 6)
                            Text(subtitleText)
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundStyle(GlassPalette.secondaryText(scheme))
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    if let snap = snapshot {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(String(format: "%.1f GB", snap.cycle.remainingGb))
                                .font(.system(size: 15, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(GlassPalette.primaryText(scheme))
                            Text("剩余")
                                .font(.system(size: 11))
                                .foregroundStyle(GlassPalette.secondaryText(scheme))
                        }
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(GlassPalette.secondaryText(scheme).opacity(0.6))
                }

                if let snap = snapshot {
                    let pct = min(1.0, max(0.0, snap.cycle.usedPct / 100.0))
                    VStack(spacing: 5) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07))
                                Capsule()
                                    .fill(barColor)
                                    .frame(width: max(6, geo.size.width * pct))
                            }
                        }
                        .frame(height: 5)

                        HStack {
                            HStack(spacing: 4) {
                                Text(String(format: "已用 %.2f / %.0f GB", snap.cycle.estimatedUsedGb, snap.cycle.totalGb))
                                    .font(.system(size: 11.5))
                                    .monospacedDigit()
                                    .foregroundStyle(GlassPalette.secondaryText(scheme))
                                Text(String(format: "%.0f%%", snap.cycle.usedPct))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(barColor)
                            }
                            Spacer()
                            Text(String(format: "今日 %.2f GB", snap.ledger.todayGb))
                                .font(.system(size: 11.5))
                                .monospacedDigit()
                                .foregroundStyle(GlassPalette.secondaryText(scheme))
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frostedGlassCard(cornerRadius: 16, hovered: isHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) { isHovered = hovering }
        }
    }

    private var subtitleText: String {
        guard let snap = snapshot else { return "正在读取…" }
        if !snap.router.connected { return "未连接局域网" }
        var parts = ["\(snap.router.carrier.short) \(snap.router.networkType)"]
        if let st = snap.throttle.lastSpeedtest {
            parts.append(String(format: "↓%.1f Mbps", st.rxMbps))
        } else if snap.throttle.state == "throttled" {
            parts.append("疑似限速")
        } else if snap.router.rxMbps >= 0.1 {
            parts.append(String(format: "↓%.1f Mbps", snap.router.rxMbps))
        }
        return parts.joined(separator: " · ")
    }
}

private struct MijiaHubCard: View {
    @Environment(\.colorScheme) private var scheme
    let viewState: AppViewState
    let onlineCount: Int
    let totalCount: Int
    let onOpen: () -> Void

    @State private var isHovered = false

    private var statusColor: Color {
        switch viewState {
        case .ready:
            return onlineCount > 0 ? GlassPalette.statusOnline : GlassPalette.statusOffline
        case .error:
            return GlassPalette.statusError
        case .loggedOut, .loading:
            return GlassPalette.statusOffline
        }
    }

    private var subtitleText: String {
        switch viewState {
        case .ready:
            return totalCount > 0 ? "\(onlineCount) / \(totalCount) 台在线" : "暂无设备"
        case .loading:
            return "连接中…"
        case .loggedOut:
            return "点击扫码登录"
        case .error:
            return "连接异常 · 点击重试"
        }
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(GlassPalette.clearGlassFill(scheme, hovered: isHovered))
                        .frame(width: 38, height: 38)
                        .overlay {
                            Circle().strokeBorder(
                                Color.white.opacity(scheme == .dark ? 0.14 : 0.72),
                                lineWidth: 0.8
                            )
                        }
                    Image(systemName: "lightbulb.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(GlassPalette.primaryText(scheme))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("米家")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(GlassPalette.primaryText(scheme))

                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 6, height: 6)
                        Text(subtitleText)
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(GlassPalette.secondaryText(scheme))
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(GlassPalette.secondaryText(scheme).opacity(0.6))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frostedGlassCard(cornerRadius: 16, hovered: isHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) { isHovered = hovering }
        }
    }
}
