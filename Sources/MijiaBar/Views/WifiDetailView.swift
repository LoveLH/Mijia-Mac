import AppKit
import SwiftUI

struct WifiDetailView: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var store: MijiaStore

    @State private var pendingSwitchTarget: String?
    @State private var showMoreDetails = false
    @State private var showTokenInput = false
    @State private var tokenInputText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            navHeader

            if let snap = store.wifiSnapshot {
                VStack(spacing: 10) {
                    quotaCard(snap)
                    carrierSwitchCard(snap)
                    speedCard(snap)
                    moreDetailsCard(snap)
                }
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("正在读取设备状态…")
                        .font(.system(size: 13))
                        .foregroundStyle(GlassPalette.secondaryText(scheme))
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            }
        }
    }

    // MARK: - Top Navigation Header

    private var navHeader: some View {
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
                Text("中兴 F50 Pro")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(GlassPalette.primaryText(scheme))
                if let snap = store.wifiSnapshot, snap.router.connected {
                    let bandText = snap.router.band.isEmpty ? snap.router.networkType : "\(snap.router.networkType) \(snap.router.band)"
                    Text("\(snap.router.carrier.name) · \(bandText)")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(GlassPalette.secondaryText(scheme))
                } else {
                    Text("随身 WiFi")
                        .font(.system(size: 11.5))
                        .foregroundStyle(GlassPalette.secondaryText(scheme))
                }
            }

            Spacer()

            Button {
                if store.wifiSnapshot?.cloud.tokenConfigured == true {
                    store.triggerWifiCloudRefresh()
                } else {
                    Task { await store.refreshWifiStatus() }
                }
            } label: {
                if store.isWifiRefreshingCloud {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(GlassPalette.primaryText(scheme))
                }
            }
            .buttonStyle(GlassIconButtonStyle(size: 28))
            .disabled(store.isWifiRefreshingCloud)
            .help("刷新云端用量")
        }
    }

    // MARK: - 1. Quota Card (Quiet Apple Bento)

    private func quotaCard(_ snap: WifiSnapshot) -> some View {
        let pct = min(1.0, max(0.0, snap.cycle.usedPct / 100.0))
        let barColor = GlassPalette.usageColor(for: snap.cycle.usedPct)
        let dailyColor: Color = snap.ledger.dailyLimitPct >= 60
            ? GlassPalette.usageColor(for: snap.ledger.dailyLimitPct)
            : GlassPalette.secondaryText(scheme)

        let shortCycle: String = {
            let s = snap.cloud.cycleStart.dropFirst(5).replacingOccurrences(of: "-", with: ".")
            let e = snap.cloud.cycleEnd.dropFirst(5).replacingOccurrences(of: "-", with: ".")
            return "\(s) – \(e)"
        }()

        let shortSync: String = {
            let parts = snap.cloud.lastSyncTime.split(separator: " ")
            if parts.count == 2 {
                return String(parts[1].prefix(5))
            }
            return snap.cloud.lastSyncTime
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(snap.cloud.packageName) · 第\(snap.cloud.cycleIndex)/\(snap.cloud.cycleTotal)期")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(GlassPalette.secondaryText(scheme))
                Spacer()
                Text(shortCycle)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(GlassPalette.secondaryText(scheme))
            }

            HStack(alignment: .lastTextBaseline, spacing: 5) {
                Text(String(format: "%.2f", snap.cycle.estimatedUsedGb))
                    .font(.system(size: 28, weight: .bold))
                    .monospacedDigit()
                    .tracking(-0.5)
                    .foregroundStyle(GlassPalette.primaryText(scheme))
                Text(String(format: "/ %.0f GB", snap.cycle.totalGb))
                    .font(.system(size: 13.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(GlassPalette.secondaryText(scheme))
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(String(format: "剩 %.2f GB", snap.cycle.remainingGb))
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(GlassPalette.primaryText(scheme))
                    Text(String(format: "已用 %.1f%%", snap.cycle.usedPct))
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(barColor)
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(8, geo.size.width * pct))
                }
            }
            .frame(height: 6)

            HStack {
                Text(String(format: "今日 %.2f / 50 GB", snap.ledger.todayGb))
                    .font(.system(size: 12, weight: snap.ledger.dailyLimitPct >= 60 ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(dailyColor)
                Spacer()
                Text("同步于 \(shortSync)")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(GlassPalette.secondaryText(scheme))
            }
        }
        .padding(14)
        .frostedGlassCard(cornerRadius: 16)
    }

    // MARK: - 2. Carrier Switcher Card (Native Segmented Control)

    private func carrierSwitchCard(_ snap: WifiSnapshot) -> some View {
        let isDx = snap.router.carrier.code == "dx"
        let isYd = snap.router.carrier.code == "yd"
        let dxSig = snap.cloud.dxSignal.isEmpty ? (isDx && snap.router.rsrpDbm != nil ? "\(snap.router.rsrpDbm!) dBm" : "") : snap.cloud.dxSignal.replacingOccurrences(of: "dbm", with: " dBm")
        let ydSig = snap.cloud.ydSignal.isEmpty ? (isYd && snap.router.rsrpDbm != nil ? "\(snap.router.rsrpDbm!) dBm" : "") : snap.cloud.ydSignal.replacingOccurrences(of: "dbm", with: " dBm")

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("网络")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(GlassPalette.primaryText(scheme))
                Spacer()
                Text("电信 80G 管控 · 移动无限额")
                    .font(.system(size: 11.5))
                    .foregroundStyle(GlassPalette.secondaryText(scheme))
            }

            HStack(spacing: 4) {
                carrierSegment(
                    title: "中国电信",
                    signal: dxSig,
                    selected: snap.router.connected && isDx,
                    disabled: !snap.router.connected || store.isWifiSwitchingCarrier || !snap.router.passwordConfigured
                ) {
                    guard !isDx else { return }
                    withAnimation(.easeOut(duration: 0.14)) { pendingSwitchTarget = "dx" }
                    store.bumpWifiLayout()
                }

                carrierSegment(
                    title: "中国移动",
                    signal: ydSig,
                    selected: snap.router.connected && isYd,
                    disabled: !snap.router.connected || store.isWifiSwitchingCarrier || !snap.router.passwordConfigured
                ) {
                    guard !isYd else { return }
                    withAnimation(.easeOut(duration: 0.14)) { pendingSwitchTarget = "yd" }
                    store.bumpWifiLayout()
                }
            }
            .glassSegmentedTrack(cornerRadius: 12)

            if let target = pendingSwitchTarget {
                let name = target == "dx" ? "中国电信" : "中国移动"
                HStack(spacing: 8) {
                    Text("切至\(name)？将短暂断网约 25 秒")
                        .font(.system(size: 12))
                        .foregroundStyle(GlassPalette.primaryText(scheme))
                    Spacer()
                    Button("取消") {
                        withAnimation(.easeOut(duration: 0.14)) { pendingSwitchTarget = nil }
                        store.bumpWifiLayout()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(GlassPalette.secondaryText(scheme))

                    Button("切换") {
                        pendingSwitchTarget = nil
                        store.bumpWifiLayout()
                        store.switchWifiCarrier(to: target)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(GlassPalette.accent(scheme))
                    .clipShape(Capsule())
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frostedGlassCard(cornerRadius: 16)
    }

    private func carrierSegment(
        title: String,
        signal: String,
        selected: Bool,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.white : GlassPalette.primaryText(scheme))
                if !signal.isEmpty {
                    Text(signal)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(selected ? Color.white.opacity(0.82) : GlassPalette.secondaryText(scheme))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(selected ? GlassPalette.accent(scheme) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    // MARK: - 3. Throughput Card (Minimal Speed + Hairline Sparkline)

    private func speedCard(_ snap: WifiSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("下行")
                            .font(.system(size: 11))
                            .foregroundStyle(GlassPalette.secondaryText(scheme))
                        Text(String(format: "%.2f Mbps", snap.router.rxMbps))
                            .font(.system(size: 14.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(GlassPalette.primaryText(scheme))
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text("上行")
                            .font(.system(size: 11))
                            .foregroundStyle(GlassPalette.secondaryText(scheme))
                        Text(String(format: "%.2f Mbps", snap.router.txMbps))
                            .font(.system(size: 14.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(GlassPalette.primaryText(scheme))
                    }
                }

                Spacer()

                if let st = snap.throttle.lastSpeedtest {
                    HStack(spacing: 4) {
                        if snap.throttle.state == "throttled" {
                            Circle()
                                .fill(GlassPalette.statusWarning)
                                .frame(width: 6, height: 6)
                        }
                        Text(String(format: "实测 %.1fM", st.rxMbps))
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(GlassPalette.secondaryText(scheme))
                    }
                    .padding(.trailing, 4)
                }

                Button {
                    store.runWifiSpeedtest()
                } label: {
                    HStack(spacing: 4) {
                        if store.isWifiSpeedtesting {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(store.isWifiSpeedtesting ? "测速中" : "测速")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(GlassPalette.primaryText(scheme))
                    }
                    .padding(.horizontal, 12)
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
                .disabled(store.isWifiSpeedtesting || !snap.router.connected)
            }

            QuietSparklineView(
                points: snap.ledger.history,
                lineColor: GlassPalette.accent(scheme)
            )
            .frame(height: 36)
        }
        .padding(14)
        .frostedGlassCard(cornerRadius: 16)
    }

    // MARK: - 4. Collapsed Device Details & Settings Row

    private func moreDetailsCard(_ snap: WifiSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) { showMoreDetails.toggle() }
                store.bumpWifiLayout()
            } label: {
                HStack {
                    Text("详情与设置")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(GlassPalette.primaryText(scheme))
                    Spacer()
                    Image(systemName: showMoreDetails ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(GlassPalette.secondaryText(scheme))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showMoreDetails {
                VStack(spacing: 6) {
                    Rectangle()
                        .fill(GlassPalette.dividerColor(scheme))
                        .frame(height: 0.5)

                    detailRow("设备号", snap.cloud.shortcode)
                    if snap.router.connected {
                        let radio = [
                            snap.router.band.isEmpty ? nil : (snap.router.bandwidthMhz > 0 ? "\(snap.router.band) \(snap.router.bandwidthMhz)MHz" : snap.router.band),
                            snap.router.rsrpDbm.map { "\($0) dBm" },
                            snap.router.snrDb.isEmpty ? nil : "SINR \(snap.router.snrDb)",
                            snap.router.qci.isEmpty ? nil : "QCI \(snap.router.qci)"
                        ].compactMap { $0 }.joined(separator: " · ")
                        if !radio.isEmpty {
                            detailRow("射频", radio)
                        }
                        detailRow("终端 / IP", "\(snap.router.stationCount) 台 · \(snap.router.wanIp.isEmpty ? "--" : snap.router.wanIp)")
                        if let rGb = snap.discrepancy.routerGb {
                            detailRow("路由器统计", String(format: "%.2f GB（每月1日清零，仅参考）", rGb))
                        }
                    }
                    detailRow("套餐规则", "电信 80G 管控 · 单日 50G 停机 · 30日清零")
                    detailRow("云端数据源", snap.cloud.tokenConfigured ? "Seecom 实时接口（自动续期）" : "未连接 Token")

                    HStack(spacing: 14) {
                        Button(showTokenInput ? "收起 Token" : "更新 Token") {
                            withAnimation(.easeOut(duration: 0.14)) { showTokenInput.toggle() }
                            store.bumpWifiLayout()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(GlassPalette.accent(scheme))

                        Button("打开路由器后台") {
                            if let url = URL(string: snap.router.host) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(GlassPalette.secondaryText(scheme))

                        Spacer()
                    }
                    .padding(.top, 4)

                    if showTokenInput {
                        HStack(spacing: 6) {
                            TextField("粘贴 Authorization Token / curl…", text: $tokenInputText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11.5, design: .monospaced))
                                .padding(7)
                                .background(GlassPalette.clearGlassFill(scheme))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                            Button("保存") {
                                let raw = tokenInputText
                                store.configureWifiCloud(rawInput: raw, shortcode: snap.cloud.shortcode) { ok in
                                    if ok {
                                        tokenInputText = ""
                                        showTokenInput = false
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(GlassPalette.accent(scheme))
                            .clipShape(Capsule())
                            .disabled(tokenInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frostedGlassCard(cornerRadius: 16)
    }

    private func detailRow(_ key: String, _ val: String) -> some View {
        HStack {
            Text(key)
                .font(.system(size: 12))
                .foregroundStyle(GlassPalette.secondaryText(scheme))
            Spacer(minLength: 8)
            Text(val)
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(GlassPalette.primaryText(scheme))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

private struct QuietSparklineView: View {
    @Environment(\.colorScheme) private var scheme
    let points: [WifiSpeedPoint]
    let lineColor: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let maxVal = max(6.0, (points.map { max($0.rxMbps, $0.txMbps) }.max() ?? 6.0) * 1.15)
            let fiveLineY = h - CGFloat(5.0 / maxVal) * h

            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(scheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.03))

                // Whisper-thin 5 Mbps reference line
                Path { p in
                    p.move(to: CGPoint(x: 6, y: fiveLineY))
                    p.addLine(to: CGPoint(x: w - 6, y: fiveLineY))
                }
                .stroke(GlassPalette.secondaryText(scheme).opacity(0.28), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))

                if points.count >= 2 {
                    Path { p in
                        for (idx, pt) in points.enumerated() {
                            let x = 6 + (w - 12) * CGFloat(idx) / CGFloat(max(1, points.count - 1))
                            let y = h - 4 - CGFloat(min(maxVal, pt.rxMbps) / maxVal) * (h - 8)
                            if idx == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }
                    .stroke(lineColor.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}
