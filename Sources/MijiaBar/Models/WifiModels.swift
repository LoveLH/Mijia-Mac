import Foundation

struct WifiCarrierInfo: Equatable {
    let code: String
    let name: String
    let short: String
}

struct WifiRouterInfo: Equatable {
    let connected: Bool
    let authenticated: Bool
    let passwordConfigured: Bool
    let error: String
    let host: String
    let modelName: String
    let firmwareVersion: String
    let ssid: String
    let imei: String
    let iccid: String
    let simSlot: String
    let carrier: WifiCarrierInfo
    let networkType: String
    let signalBars: Int
    let rsrpDbm: Int?
    let rsrqDb: String
    let snrDb: String
    let band: String
    let bandwidthMhz: Int
    let pci: String
    let qci: String
    let dlQam: String
    let ulQam: String
    let wanIp: String
    let ipv6WanIp: String
    let supportsCt: Bool
    let supportsCm: Bool
    let rxMbps: Double
    let txMbps: Double
    let monthlyTotalGb: Double
    let monthlyTimeSec: Int
    let clearDate: String
    let autoClear: Bool
    let stationCount: Int
}

struct WifiCloudInfo: Equatable {
    let source: String
    let sourceLabel: String
    let shortcode: String
    let deviceModel: String
    let wifiName: String
    let packageName: String
    let packageTerm: String
    let cycleIndex: Int
    let cycleTotal: Int
    let cycleStart: String
    let cycleEnd: String
    let usedGb: Double
    let totalGb: Double
    let remainingGb: Double
    let statusStr: String
    let lastSyncTime: String
    let tokenConfigured: Bool
    let refreshTokenConfigured: Bool
    let lastError: String
    let rawDeviceJson: String
    let reportDailyGb: Double
    let platformLimitSpeed: String
    let dxChannel: String
    let ydChannel: String
    let dxSignal: String
    let ydSignal: String
}

struct WifiCycleInfo: Equatable {
    let cloudUsedGb: Double
    let localDeltaGb: Double
    let estimatedUsedGb: Double
    let totalGb: Double
    let remainingGb: Double
    let usedPct: Double
    let daysLeft: Int
    let hoursLeft: Double
    let dailyBudgetGb: Double
}

struct WifiSpeedPoint: Equatable {
    let t: Double
    let rxMbps: Double
    let txMbps: Double
}

struct WifiCarrierBucket: Equatable {
    let code: String
    let name: String
    let totalGb: Double
    let todayGb: Double
}

struct WifiLedgerInfo: Equatable {
    let trackingSince: String
    let todayGb: Double
    let dailyLimitGb: Double
    let dailyLimitPct: Double
    let dxBucket: WifiCarrierBucket
    let ydBucket: WifiCarrierBucket
    let peakRxMbps: Double
    let peakTxMbps: Double
    let anomalies: [String]
    let history: [WifiSpeedPoint]
}

struct WifiSpeedtestResult: Equatable {
    let rxMbps: Double
    let bytesMb: Double
    let elapsedSec: Double
    let host: String
    let testedAt: String
}

struct WifiThrottleInfo: Equatable {
    let state: String // idle, normal, throttled, slow, offline
    let badge: String
    let detail: String
    let lastSpeedtest: WifiSpeedtestResult?
}

struct WifiDiscrepancyInfo: Equatable {
    let routerGb: Double?
    let cloudGb: Double
    let gapGb: Double?
    let routerClearDate: String
    let cloudCycle: String
}

struct WifiRuleItem: Identifiable, Equatable {
    let id: String
    let severity: String
    let title: String
    let detail: String
}

struct WifiSnapshot: Equatable {
    let router: WifiRouterInfo
    let cloud: WifiCloudInfo
    let cycle: WifiCycleInfo
    let ledger: WifiLedgerInfo
    let throttle: WifiThrottleInfo
    let discrepancy: WifiDiscrepancyInfo
    let rules: [WifiRuleItem]
    let secretsPath: String

    static func parse(from dict: [String: Any]) -> WifiSnapshot? {
        guard let r = dict["router"] as? [String: Any],
              let c = dict["cloud"] as? [String: Any],
              let cy = dict["cycle"] as? [String: Any],
              let l = dict["ledger"] as? [String: Any],
              let th = dict["throttle"] as? [String: Any],
              let disc = dict["discrepancy"] as? [String: Any] else {
            return nil
        }

        let carrierRaw = r["carrier"] as? [String: Any] ?? [:]
        let carrier = WifiCarrierInfo(
            code: carrierRaw["code"] as? String ?? "unknown",
            name: carrierRaw["name"] as? String ?? "未连接",
            short: carrierRaw["short"] as? String ?? "离线"
        )

        let router = WifiRouterInfo(
            connected: r["connected"] as? Bool ?? false,
            authenticated: r["authenticated"] as? Bool ?? false,
            passwordConfigured: r["password_configured"] as? Bool ?? false,
            error: r["error"] as? String ?? "",
            host: r["host"] as? String ?? "http://192.168.0.1",
            modelName: r["model_name"] as? String ?? "F50 Pro",
            firmwareVersion: r["firmware_version"] as? String ?? "",
            ssid: r["ssid"] as? String ?? "",
            imei: r["imei"] as? String ?? "",
            iccid: r["iccid"] as? String ?? "",
            simSlot: r["sim_slot"] as? String ?? "",
            carrier: carrier,
            networkType: r["network_type"] as? String ?? "",
            signalBars: (r["signal_bars"] as? NSNumber)?.intValue ?? 0,
            rsrpDbm: (r["rsrp_dbm"] as? NSNumber)?.intValue,
            rsrqDb: r["rsrq_db"] as? String ?? "",
            snrDb: r["snr_db"] as? String ?? "",
            band: r["band"] as? String ?? "",
            bandwidthMhz: (r["bandwidth_mhz"] as? NSNumber)?.intValue ?? 0,
            pci: r["pci"] as? String ?? "",
            qci: r["qci"] as? String ?? "",
            dlQam: r["dl_qam"] as? String ?? "",
            ulQam: r["ul_qam"] as? String ?? "",
            wanIp: r["wan_ip"] as? String ?? "",
            ipv6WanIp: r["ipv6_wan_ip"] as? String ?? "",
            supportsCt: r["supports_ct"] as? Bool ?? true,
            supportsCm: r["supports_cm"] as? Bool ?? true,
            rxMbps: (r["rx_mbps"] as? NSNumber)?.doubleValue ?? 0,
            txMbps: (r["tx_mbps"] as? NSNumber)?.doubleValue ?? 0,
            monthlyTotalGb: (r["monthly_total_gb"] as? NSNumber)?.doubleValue ?? 0,
            monthlyTimeSec: (r["monthly_time_sec"] as? NSNumber)?.intValue ?? 0,
            clearDate: r["clear_date"] as? String ?? "1",
            autoClear: r["auto_clear"] as? Bool ?? true,
            stationCount: (r["station_count"] as? NSNumber)?.intValue ?? 0
        )

        let cloud = WifiCloudInfo(
            source: c["source"] as? String ?? "verified_baseline",
            sourceLabel: c["source_label"] as? String ?? "基线快照",
            shortcode: c["shortcode"] as? String ?? "",
            deviceModel: c["device_model"] as? String ?? "F50 Pro",
            wifiName: c["wifi_name"] as? String ?? "",
            packageName: c["package_name"] as? String ?? "双网年包（每月200G）",
            packageTerm: c["package_term"] as? String ?? "",
            cycleIndex: (c["cycle_index"] as? NSNumber)?.intValue ?? 5,
            cycleTotal: (c["cycle_total"] as? NSNumber)?.intValue ?? 12,
            cycleStart: c["cycle_start"] as? String ?? "",
            cycleEnd: c["cycle_end"] as? String ?? "",
            usedGb: (c["used_gb"] as? NSNumber)?.doubleValue ?? 0,
            totalGb: (c["total_gb"] as? NSNumber)?.doubleValue ?? 200,
            remainingGb: (c["remaining_gb"] as? NSNumber)?.doubleValue ?? 0,
            statusStr: c["status_str"] as? String ?? "",
            lastSyncTime: c["last_sync_time"] as? String ?? "",
            tokenConfigured: c["token_configured"] as? Bool ?? false,
            refreshTokenConfigured: c["refresh_token_configured"] as? Bool ?? false,
            lastError: c["last_error"] as? String ?? "",
            rawDeviceJson: c["raw_device_json"] as? String ?? "",
            reportDailyGb: (c["report_daily_gb"] as? NSNumber)?.doubleValue ?? 0,
            platformLimitSpeed: c["platform_limit_speed"] as? String ?? "0",
            dxChannel: c["dx_channel"] as? String ?? "",
            ydChannel: c["yd_channel"] as? String ?? "",
            dxSignal: c["dx_signal"] as? String ?? "",
            ydSignal: c["yd_signal"] as? String ?? ""
        )

        let cycle = WifiCycleInfo(
            cloudUsedGb: (cy["cloud_used_gb"] as? NSNumber)?.doubleValue ?? 0,
            localDeltaGb: (cy["local_delta_gb"] as? NSNumber)?.doubleValue ?? 0,
            estimatedUsedGb: (cy["estimated_used_gb"] as? NSNumber)?.doubleValue ?? 0,
            totalGb: (cy["total_gb"] as? NSNumber)?.doubleValue ?? 200,
            remainingGb: (cy["remaining_gb"] as? NSNumber)?.doubleValue ?? 0,
            usedPct: (cy["used_pct"] as? NSNumber)?.doubleValue ?? 0,
            daysLeft: (cy["days_left"] as? NSNumber)?.intValue ?? 1,
            hoursLeft: (cy["hours_left"] as? NSNumber)?.doubleValue ?? 0,
            dailyBudgetGb: (cy["daily_budget_gb"] as? NSNumber)?.doubleValue ?? 0
        )

        let carriersMap = l["carriers"] as? [String: [String: Any]] ?? [:]
        func parseBucket(_ code: String, _ fallbackName: String) -> WifiCarrierBucket {
            let b = carriersMap[code] ?? [:]
            return WifiCarrierBucket(
                code: code,
                name: b["name"] as? String ?? fallbackName,
                totalGb: (b["total_gb"] as? NSNumber)?.doubleValue ?? 0,
                todayGb: (b["today_gb"] as? NSNumber)?.doubleValue ?? 0
            )
        }

        let rawHist = l["history"] as? [[String: Any]] ?? []
        let history = rawHist.map { item in
            WifiSpeedPoint(
                t: (item["t"] as? NSNumber)?.doubleValue ?? 0,
                rxMbps: (item["rx_mbps"] as? NSNumber)?.doubleValue ?? 0,
                txMbps: (item["tx_mbps"] as? NSNumber)?.doubleValue ?? 0
            )
        }

        let ledger = WifiLedgerInfo(
            trackingSince: l["tracking_since"] as? String ?? "",
            todayGb: (l["today_gb"] as? NSNumber)?.doubleValue ?? 0,
            dailyLimitGb: (l["daily_limit_gb"] as? NSNumber)?.doubleValue ?? 50,
            dailyLimitPct: (l["daily_limit_pct"] as? NSNumber)?.doubleValue ?? 0,
            dxBucket: parseBucket("dx", "中国电信"),
            ydBucket: parseBucket("yd", "中国移动"),
            peakRxMbps: (l["peak_rx_mbps"] as? NSNumber)?.doubleValue ?? 0,
            peakTxMbps: (l["peak_tx_mbps"] as? NSNumber)?.doubleValue ?? 0,
            anomalies: l["anomalies"] as? [String] ?? [],
            history: history
        )

        let stRaw = th["last_speedtest"] as? [String: Any]
        let lastSpeedtest: WifiSpeedtestResult? = stRaw.map { st in
            WifiSpeedtestResult(
                rxMbps: (st["rx_mbps"] as? NSNumber)?.doubleValue ?? 0,
                bytesMb: (st["bytes_mb"] as? NSNumber)?.doubleValue ?? 0,
                elapsedSec: (st["elapsed_sec"] as? NSNumber)?.doubleValue ?? 0,
                host: st["host"] as? String ?? "",
                testedAt: st["tested_at"] as? String ?? ""
            )
        }

        let throttle = WifiThrottleInfo(
            state: th["state"] as? String ?? "idle",
            badge: th["badge"] as? String ?? "空闲",
            detail: th["detail"] as? String ?? "",
            lastSpeedtest: lastSpeedtest
        )

        let discrepancy = WifiDiscrepancyInfo(
            routerGb: (disc["router_gb"] as? NSNumber)?.doubleValue,
            cloudGb: (disc["cloud_gb"] as? NSNumber)?.doubleValue ?? 0,
            gapGb: (disc["gap_gb"] as? NSNumber)?.doubleValue,
            routerClearDate: disc["router_clear_date"] as? String ?? "1",
            cloudCycle: disc["cloud_cycle"] as? String ?? ""
        )

        let rawRules = dict["rules"] as? [[String: Any]] ?? []
        let rules = rawRules.compactMap { item -> WifiRuleItem? in
            guard let id = item["id"] as? String,
                  let title = item["title"] as? String,
                  let detail = item["detail"] as? String else { return nil }
            return WifiRuleItem(
                id: id,
                severity: item["severity"] as? String ?? "info",
                title: title,
                detail: detail
            )
        }

        return WifiSnapshot(
            router: router,
            cloud: cloud,
            cycle: cycle,
            ledger: ledger,
            throttle: throttle,
            discrepancy: discrepancy,
            rules: rules,
            secretsPath: dict["secrets_path"] as? String ?? "~/.config/homepulse/local_secrets.json"
        )
    }
}
