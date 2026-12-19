import SwiftUI

struct DeviceDetailSheet: View {
    @Environment(\.colorScheme) private var scheme
    let device: MijiaDevice
    @ObservedObject var store: MijiaStore

    private var visibleProperties: [DeviceProperty] {
        guard let props = store.activeDetailData?.properties else { return [] }
        return props.filter { prop in
            if prop.type == "string" { return false }
            if !prop.writable && !prop.readable { return false }
            if !prop.writable && prop.value == nil { return false }
            return prop.type == "bool" || !prop.valueList.isEmpty || prop.range != nil || !prop.writable
        }
    }

    private var powerProp: DeviceProperty? {
        visibleProperties.first(where: { $0.name == "on" && $0.writable && $0.type == "bool" })
    }

    private var selectorProps: [DeviceProperty] {
        visibleProperties.filter { $0.writable && !$0.valueList.isEmpty }
    }

    private var sliderProps: [DeviceProperty] {
        visibleProperties.filter { $0.writable && $0.valueList.isEmpty && $0.range != nil }
    }

    private var groupedToggleAndReadOnlyProps: [DeviceProperty] {
        visibleProperties.filter { prop in
            if prop.id == powerProp?.id { return false }
            if prop.writable && !prop.valueList.isEmpty { return false }
            if prop.writable && prop.range != nil { return false }
            return true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Control Center Drill-Down Header
            HStack(spacing: 10) {
                Button {
                    store.closeDeviceDetail()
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
                    Text(device.displayName)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(GlassPalette.primaryText(scheme))
                        .lineLimit(1)
                    Text(device.roomName)
                        .font(.system(size: 12))
                        .foregroundStyle(GlassPalette.secondaryText(scheme))
                }

                Spacer()

                Button {
                    store.refreshActiveDetail()
                } label: {
                    if store.isDetailLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(GlassPalette.primaryText(scheme))
                    }
                }
                .buttonStyle(GlassIconButtonStyle(size: 28))
                .disabled(store.isDetailLoading)
                .help("刷新状态")
            }

            if store.isDetailLoading && store.activeDetailData == nil {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("正在读取设备状态…")
                        .font(.system(size: 13))
                        .foregroundStyle(GlassPalette.secondaryText(scheme))
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else if visibleProperties.isEmpty {
                Text("暂无可展示的控制项")
                    .font(.system(size: 13))
                    .foregroundStyle(GlassPalette.secondaryText(scheme))
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 10) {
                        // 1. Hero Power Card
                        if let powerProp {
                            heroPowerCard(prop: powerProp)
                        }

                        // 2. Segmented / Grid Selector Cards
                        ForEach(selectorProps) { prop in
                            selectorCard(prop: prop)
                        }

                        // 3. Control Center Sliders
                        if !sliderProps.isEmpty {
                            VStack(spacing: 12) {
                                ForEach(Array(sliderProps.enumerated()), id: \.element.id) { index, prop in
                                    if index > 0 {
                                        Divider()
                                            .overlay(GlassPalette.dividerColor(scheme))
                                    }
                                    if let range = prop.range {
                                        let currentNum: Double = {
                                            if case .number(let n) = prop.value { return n }
                                            return Double(range.min)
                                        }()
                                        ControlCenterSlider(
                                            title: prop.label,
                                            value: currentNum,
                                            range: Double(range.min)...Double(range.max),
                                            step: Double(max(1, range.step)),
                                            unit: unitSuffix(for: prop),
                                            onCommit: { newVal in
                                                store.setDeviceProperty(
                                                    did: device.did,
                                                    prop: prop,
                                                    value: .number(newVal)
                                                )
                                            }
                                        )
                                    }
                                }
                            }
                            .padding(12)
                            .frostedGlassCard(cornerRadius: 16)
                        }

                        // 4. Unified Settings & Status Card
                        if !groupedToggleAndReadOnlyProps.isEmpty {
                            VStack(spacing: 0) {
                                ForEach(Array(groupedToggleAndReadOnlyProps.enumerated()), id: \.element.id) { index, prop in
                                    if index > 0 {
                                        Rectangle()
                                            .fill(GlassPalette.dividerColor(scheme))
                                            .frame(height: 0.5)
                                            .padding(.horizontal, 12)
                                    }
                                    groupedSettingRow(prop: prop)
                                }
                            }
                            .frostedGlassCard(cornerRadius: 16)
                        }

                        // 5. Actions（开始清扫/暂停/回充等）
                        if let actions = store.activeDetailData?.actions, !actions.isEmpty {
                            LazyVGrid(
                                columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                                spacing: 8
                            ) {
                                ForEach(actions) { action in
                                    Button {
                                        store.runDeviceAction(did: device.did, action: action)
                                    } label: {
                                        Text(action.label)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(GlassPalette.primaryText(scheme))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 9)
                                            .background(GlassPalette.clearGlassFill(scheme))
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 430)
            }
        }
    }

    @ViewBuilder
    private func heroPowerCard(prop: DeviceProperty) -> some View {
        let isOn: Bool = {
            if case .bool(let b) = prop.value { return b }
            return false
        }()
        let isBusy = store.busyPropKeys.contains(prop.id)

        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(isOn ? GlassPalette.accent(scheme) : GlassPalette.clearGlassFill(scheme))
                    .frame(width: 42, height: 42)
                    .overlay {
                        Circle().strokeBorder(
                            Color.white.opacity(isOn ? 0.38 : (scheme == .dark ? 0.14 : 0.72)),
                            lineWidth: 0.9
                        )
                    }
                Image(systemName: device.category.sfSymbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isOn ? Color.white : GlassPalette.primaryText(scheme))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("电源状态")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(GlassPalette.primaryText(scheme))
                HStack(spacing: 5) {
                    Circle()
                        .fill(isOn ? GlassPalette.statusOnline : GlassPalette.statusOffline)
                        .frame(width: 6, height: 6)
                    Text(isOn ? "运行中" : "已关闭")
                        .font(.system(size: 12))
                        .foregroundStyle(GlassPalette.secondaryText(scheme))
                }
            }

            Spacer()

            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 4)
            }

            Toggle("", isOn: Binding(
                get: { isOn },
                set: { newVal in
                    store.setDeviceProperty(did: device.did, prop: prop, value: .bool(newVal))
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(GlassPalette.accent(scheme))
        }
        .padding(12)
        .frostedGlassCard(cornerRadius: 16, active: isOn)
    }

    @ViewBuilder
    private func selectorCard(prop: DeviceProperty) -> some View {
        let currentInt: Int? = {
            if case .number(let n) = prop.value { return Int(n.rounded()) }
            return nil
        }()
        let isBusy = store.busyPropKeys.contains(prop.id)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(prop.label)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(GlassPalette.primaryText(scheme))
                Spacer()
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if prop.valueList.count <= 3 {
                HStack(spacing: 4) {
                    ForEach(prop.valueList) { opt in
                        let selected = currentInt == opt.value
                        Button {
                            store.setDeviceProperty(did: device.did, prop: prop, value: .number(Double(opt.value)))
                        } label: {
                            Text(opt.label)
                                .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                .monospacedDigit()
                                .foregroundStyle(selected ? Color.white : GlassPalette.primaryText(scheme))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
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
            } else {
                let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(prop.valueList) { opt in
                        let selected = currentInt == opt.value
                        Button {
                            store.setDeviceProperty(did: device.did, prop: prop, value: .number(Double(opt.value)))
                        } label: {
                            Text(opt.label)
                                .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                .monospacedDigit()
                                .foregroundStyle(selected ? Color.white : GlassPalette.primaryText(scheme))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(
                                    selected
                                        ? GlassPalette.accent(scheme)
                                        : GlassPalette.clearGlassFill(scheme)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(
                                            Color.white.opacity(selected ? 0.35 : (scheme == .dark ? 0.10 : 0.60)),
                                            lineWidth: 0.8
                                        )
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .frostedGlassCard(cornerRadius: 16)
    }

    @ViewBuilder
    private func groupedSettingRow(prop: DeviceProperty) -> some View {
        let isBusy = store.busyPropKeys.contains(prop.id)
        HStack {
            Text(prop.label)
                .font(.system(size: 13.5, weight: prop.writable ? .medium : .regular))
                .foregroundStyle(
                    prop.writable
                        ? GlassPalette.primaryText(scheme)
                        : GlassPalette.secondaryText(scheme)
                )
            Spacer()
            if prop.writable && prop.type == "bool" {
                let currentBool: Bool = {
                    if case .bool(let b) = prop.value { return b }
                    return false
                }()
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.trailing, 4)
                }
                Toggle("", isOn: Binding(
                    get: { currentBool },
                    set: { newVal in
                        store.setDeviceProperty(did: device.did, prop: prop, value: .bool(newVal))
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(GlassPalette.accent(scheme))
            } else {
                Text(readOnlyText(for: prop))
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(GlassPalette.primaryText(scheme))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func unitSuffix(for prop: DeviceProperty) -> String {
        let lower = prop.name.lowercased()
        if lower.contains("countdown") || prop.label.contains("延时") { return " 分钟" }
        if lower.contains("brightness") { return "%" }
        if lower.contains("temperature") && !lower.contains("color") { return "°C" }
        if lower.contains("color-temperature") { return "K" }
        return ""
    }

    private func readOnlyText(for prop: DeviceProperty) -> String {
        switch prop.value {
        case .bool(let b):
            return b ? "开启" : "关闭"
        case .number(let n):
            let intVal = Int(n.rounded())
            if let opt = prop.valueList.first(where: { $0.value == intVal }) {
                return opt.label
            }
            return "\(intVal)\(unitSuffix(for: prop))"
        case .text(let s):
            return s
        case nil:
            return "--"
        }
    }
}
