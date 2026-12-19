import SwiftUI

struct DeviceCardView: View {
    @Environment(\.colorScheme) private var scheme
    let device: MijiaDevice
    let isOn: Bool?
    let metricText: String?
    let isBusy: Bool
    let onToggle: () -> Void
    let onOpenDetail: () -> Void
    var isFavorite: Bool = false
    var onToggleFavorite: (() -> Void)? = nil

    @State private var isHovered = false
    @State private var isPressed = false

    private var activeVisual: Bool {
        device.online && (isOn == true)
    }

    private var subtitleText: String {
        if !device.online {
            return "\(device.roomName) · 离线"
        }
        if let metricText, !metricText.isEmpty {
            return "\(device.roomName) · \(metricText)"
        }
        if isOn == true {
            return "\(device.roomName) · 已开启"
        }
        if isOn == false {
            return "\(device.roomName) · 已关闭"
        }
        return device.roomName
    }

    var body: some View {
        HStack(spacing: 12) {
            // Left: tap card body to open detail or toggle
            Button {
                if device.hasDetail && device.online {
                    onOpenDetail()
                } else if device.canPower && device.online {
                    onToggle()
                }
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(
                                activeVisual
                                    ? GlassPalette.accent(scheme)
                                    : GlassPalette.clearGlassFill(scheme, hovered: isHovered)
                            )
                            .frame(width: 40, height: 40)
                            .overlay {
                                Circle().strokeBorder(
                                    Color.white.opacity(activeVisual ? 0.38 : (scheme == .dark ? 0.14 : 0.72)),
                                    lineWidth: 0.9
                                )
                            }

                        Image(systemName: device.category.sfSymbol)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(
                                activeVisual
                                    ? Color.white
                                    : (device.online ? GlassPalette.primaryText(scheme) : GlassPalette.secondaryText(scheme))
                            )
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(device.displayName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(
                                device.online
                                    ? GlassPalette.primaryText(scheme)
                                    : GlassPalette.secondaryText(scheme)
                            )
                            .lineLimit(1)
                            .truncationMode(.tail)

                        HStack(spacing: 5) {
                            Circle()
                                .fill(
                                    !device.online
                                        ? GlassPalette.statusOffline
                                        : (isOn == true ? GlassPalette.statusOnline : GlassPalette.statusOffline.opacity(0.65))
                                )
                                .frame(width: 6, height: 6)

                            Text(subtitleText)
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundStyle(GlassPalette.secondaryText(scheme))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }

                    Spacer(minLength: 0)

                    if device.hasDetail && device.online {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(GlassPalette.secondaryText(scheme).opacity(0.72))
                            .padding(.trailing, 2)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Favorite star
            if let onToggleFavorite {
                Button(action: onToggleFavorite) {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(
                            isFavorite
                                ? Color.yellow
                                : GlassPalette.secondaryText(scheme).opacity(0.72)
                        )
                }
                .buttonStyle(.plain)
                .help(isFavorite ? "取消常用" : "设为常用")
            }

            // Right: quick power button
            if device.canPower {
                Button(action: onToggle) {
                    ZStack {
                        if isBusy {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "power")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(
                                    activeVisual
                                        ? Color.white
                                        : (device.online ? GlassPalette.primaryText(scheme) : GlassPalette.secondaryText(scheme))
                                )
                        }
                    }
                }
                .buttonStyle(GlassIconButtonStyle(size: 32, highlighted: activeVisual))
                .disabled(!device.online || isBusy)
                .help(isOn == true ? "关闭" : "开启")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .frostedGlassCard(cornerRadius: 16, active: activeVisual, hovered: isHovered)
        .scaleEffect(isPressed ? 0.985 : 1.0)
        .opacity(device.online ? 1.0 : 0.72)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in isPressed = true }
                .onEnded { _ in isPressed = false }
        )
    }
}
