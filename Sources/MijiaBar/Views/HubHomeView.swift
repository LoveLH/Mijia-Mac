import SwiftUI

struct HubHomeView: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var store: MijiaStore
    @State private var isEditingFavorites = false
    @State private var dropTargetDid: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            MijiaHubCard(
                viewState: store.viewState,
                onlineCount: store.devices.filter(\.online).count,
                totalCount: store.devices.count,
                onOpen: { store.openRoute(.mijia) }
            )

            if !store.favoriteScenes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(GlassPalette.accent(scheme))
                        Text("常用场景")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(GlassPalette.secondaryText(scheme))
                    }
                    SceneGridView(
                        scenes: store.favoriteScenes,
                        busySceneIds: store.busySceneIds,
                        onRun: { store.runScene($0) },
                        favoriteIds: store.favoriteSceneIds,
                        onToggleFavorite: { store.toggleFavoriteScene($0) }
                    )
                }
            }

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
                                onVacuumToggle: { store.vacuumToggle(for: device) },
                                vacuumState: store.vacuumStates[device.did],
                                    onOpenDetail: {
                                        store.openDeviceDetail(for: device)
                                    },
                                    isFavorite: true,
                                    onToggleFavorite: { store.toggleFavorite(device) },
                                    isEditing: isEditingFavorites,
                                    showHomeName: true,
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
