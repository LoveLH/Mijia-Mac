import SwiftUI

/// iOS 控制中心风设备块：开=彩色填充，关=灰色玻璃；点块开关，长按进详情。
struct DeviceCardView: View {
    @Environment(\.colorScheme) private var scheme
    let device: MijiaDevice
    let isOn: Bool?
    let metricText: String?
    let isBusy: Bool
    let onToggle: () -> Void
    var onVacuumToggle: (() -> Void)? = nil
    var vacuumState: String? = nil
    let onOpenDetail: () -> Void
    var isFavorite: Bool = false
    var onToggleFavorite: (() -> Void)? = nil
    var isEditing: Bool = false
    var showHomeName: Bool = false
    var onMoveLeft: (() -> Void)? = nil
    var onMoveRight: (() -> Void)? = nil

    @State private var isHovered = false
    @State private var isPressed = false

    private var vacuumSweeping: Bool {
        guard device.category == .vacuum, let vacuumState else { return false }
        let t = vacuumState.lowercased()
        return (t.contains("清扫") || t.contains("扫地") || t.contains("拖地")
            || t.contains("sweep") || t.contains("cleaning"))
            && !t.contains("暂停") && !t.contains("pause")
    }

    private var activeVisual: Bool {
        device.online && (isOn == true || vacuumSweeping)
    }

    private var tileColor: Color {
        switch device.category {
        case .light: return Color(red: 1.0, green: 0.62, blue: 0.04)
        case .ac: return Color(red: 0.04, green: 0.52, blue: 1.0)
        case .plug: return Color(red: 0.20, green: 0.78, blue: 0.35)
        case .switch: return Color(red: 0.35, green: 0.34, blue: 0.84)
        case .fan: return Color(red: 0.35, green: 0.78, blue: 0.98)
        case .purifier: return Color(red: 0.19, green: 0.82, blue: 0.78)
        case .speaker: return Color(red: 0.69, green: 0.32, blue: 0.87)
        case .sensor: return Color(red: 1.0, green: 0.23, blue: 0.19)
        case .camera: return Color(red: 0.35, green: 0.35, blue: 0.38)
        case .curtain: return Color(red: 0.64, green: 0.40, blue: 0.22)
        case .vacuum:
            return Color(red: 0.35, green: 0.55, blue: 0.95)
        case .heater: return Color(red: 1.0, green: 0.42, blue: 0.21)
        case .other: return Color(red: 0.0, green: 0.48, blue: 1.0)
        }
    }

    private var homePrefix: String {
        showHomeName && !device.homeName.isEmpty ? "\(device.homeName) · " : ""
    }

    private var subtitleText: String {
        if !device.online {
            return "\(homePrefix)\(device.roomName) · 离线"
        }
        if device.category == .vacuum, let vacuumState, !vacuumState.isEmpty {
            return "\(homePrefix)\(device.roomName) · \(vacuumState)"
        }
        if let metricText, !metricText.isEmpty {
            return "\(homePrefix)\(device.roomName) · \(metricText)"
        }
        if isOn == true {
            return "\(homePrefix)\(device.roomName) · 已开启"
        }
        if isOn == false {
            return "\(homePrefix)\(device.roomName) · 已关闭"
        }
        return "\(homePrefix)\(device.roomName)"
    }

    var body: some View {
        if isEditing {
            cardBody.draggable(device.did) { dragPreview }
        } else {
            cardBody
        }
    }

    private var dragPreview: some View {
        HStack(spacing: 8) {
            Image(systemName: device.category.sfSymbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tileColor)
            Text(device.displayName)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                ZStack {
                    Circle()
                        .fill(activeVisual ? Color.white.opacity(0.28) : tileColor.opacity(0.16))
                        .frame(width: 36, height: 36)
                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: device.category.sfSymbol)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(activeVisual ? Color.white : tileColor)
                    }
                }

                Spacer(minLength: 4)

                if let onToggleFavorite {
                    Button(action: onToggleFavorite) {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(
                                isFavorite
                                    ? Color.yellow
                                    : (activeVisual
                                        ? Color.white.opacity(0.75)
                                        : GlassPalette.secondaryText(scheme).opacity(0.72))
                            )
                            .padding(4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(!isEditing)
                    .help(isFavorite ? "取消常用" : "设为常用")
                }
            }

            Spacer(minLength: 8)

            Text(device.displayName)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(
                    activeVisual
                        ? Color.white
                        : (device.online
                            ? GlassPalette.primaryText(scheme)
                            : GlassPalette.secondaryText(scheme))
                )
                .lineLimit(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)

            Text(subtitleText)
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(
                    activeVisual
                        ? Color.white.opacity(0.85)
                        : GlassPalette.secondaryText(scheme)
                )
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    activeVisual
                        ? tileColor
                        : GlassPalette.clearGlassFill(scheme, hovered: isHovered)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(
                            Color.white.opacity(activeVisual ? 0.25 : (scheme == .dark ? 0.14 : 0.65)),
                            lineWidth: 0.9
                        )
                }
        }
        .scaleEffect(isPressed ? 0.97 : 1.0)
        .opacity(device.online ? 1.0 : 0.62)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .overlay {
            if isEditing {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        GlassPalette.accent(scheme),
                        style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                    )
            }
        }
        .overlay(alignment: .bottom) {
            if isEditing {
                HStack(spacing: 18) {
                    Button {
                        onMoveLeft?()
                    } label: {
                        Image(systemName: "chevron.left.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(GlassPalette.accent(scheme))
                    }
                    .buttonStyle(.plain)
                    .help("前移")
                    Button {
                        onMoveRight?()
                    } label: {
                        Image(systemName: "chevron.right.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(GlassPalette.accent(scheme))
                    }
                    .buttonStyle(.plain)
                    .help("后移")
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 12)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.bottom, 6)
            }
        }
        .onTapGesture {
            guard !isEditing, device.online, !isBusy else { return }
            if device.category == .vacuum {
                onVacuumToggle?()
            } else if device.canPower {
                onToggle()
            }
        }
        .onLongPressGesture(minimumDuration: isEditing ? 10000 : 0.45) {
            if !isEditing, device.hasDetail && device.online {
                onOpenDetail()
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: isEditing ? 10000 : 0)
                .onChanged { _ in if !isEditing { isPressed = true } }
                .onEnded { _ in isPressed = false }
        )
        .help(device.hasDetail ? "点按开关，长按详情" : "点按开关")
    }
}
