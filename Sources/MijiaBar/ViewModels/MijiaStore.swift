import Foundation
import SwiftUI

enum HubRoute: Equatable {
    case hub
    case mijia
}

@MainActor
final class MijiaStore: ObservableObject {
    static let allHomes = "全部家庭"
    static let allRooms = "全部"
    static let scenesTab = "场景"

    @Published var route: HubRoute = .hub
    @Published var viewState: AppViewState = .loading("正在连接米家服务…")
    @Published var userId: String = ""
    @Published var qrLoginURL: String?
    @Published var qrStatusText: String = "正在获取登录二维码…"
    @Published var qrErrorText: String?

    @Published var devices: [MijiaDevice] = []
    @Published var homes: [String] = []
    @Published var scenes: [MijiaScene] = []
    @Published var powerStates: [String: Bool] = [:]
    @Published var vacuumStates: [String: String] = [:]
    @Published var metrics: [String: String] = [:]
    @Published var busyDeviceIds: Set<String> = []
    @Published var busySceneIds: Set<String> = []

    @Published var selectedHome: String = MijiaStore.allHomes
    @Published var selectedTab: String = MijiaStore.allRooms
    @Published var selectedSpeakerId: String?
    @Published var activeDetailDevice: MijiaDevice?
    @Published var activeDetailData: DeviceDetailData?
    @Published var isDetailLoading = false
    @Published var busyPropKeys: Set<String> = []
    @Published var isRefreshing = false
    @Published var isPinned = false
    @Published var showInDock: Bool = UserDefaults.standard.bool(forKey: "showInDock") {
        didSet {
            UserDefaults.standard.set(showInDock, forKey: "showInDock")
            onDockVisibilityChanged?(showInDock)
        }
    }
    @Published var favoriteIds: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: "favoriteDeviceIds") ?? []
    ) {
        didSet {
            UserDefaults.standard.set(Array(favoriteIds), forKey: "favoriteDeviceIds")
        }
    }

    @Published var favoriteSceneIds: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: "favoriteSceneIds") ?? []
    ) {
        didSet {
            UserDefaults.standard.set(Array(favoriteSceneIds), forKey: "favoriteSceneIds")
        }
    }

    var favoriteScenes: [MijiaScene] {
        scenes.filter { favoriteSceneIds.contains($0.id) }
    }

    func isFavoriteScene(_ scene: MijiaScene) -> Bool {
        favoriteSceneIds.contains(scene.id)
    }

    func toggleFavoriteScene(_ scene: MijiaScene) {
        if favoriteSceneIds.contains(scene.id) {
            favoriteSceneIds.remove(scene.id)
        } else {
            favoriteSceneIds.insert(scene.id)
        }
    }

    var favoriteDevices: [MijiaDevice] {
        ordered(devices.filter { favoriteIds.contains($0.did) })
    }

    func isFavorite(_ device: MijiaDevice) -> Bool {
        favoriteIds.contains(device.did)
    }

    func toggleFavorite(_ device: MijiaDevice) {
        if favoriteIds.contains(device.did) {
            favoriteIds.remove(device.did)
        } else {
            favoriteIds.insert(device.did)
        }
        NotificationCenter.default.post(
            name: Notification.Name("HomePulsePanelResize"), object: nil
        )
    }

    @Published var deviceOrder: [String] = UserDefaults.standard.stringArray(
        forKey: "deviceOrder"
    ) ?? [] {
        didSet {
            UserDefaults.standard.set(deviceOrder, forKey: "deviceOrder")
        }
    }

    func ordered(_ list: [MijiaDevice]) -> [MijiaDevice] {
        let rank = Dictionary(
            uniqueKeysWithValues: deviceOrder.enumerated().map { ($1, $0) }
        )
        return list.sorted {
            (rank[$0.did] ?? Int.max) < (rank[$1.did] ?? Int.max)
        }
    }

    /// 把 dragged 设备移到 target 设备的位置（按当前可见列表顺序重排并落盘）。
    func moveDevice(draggedDid: String, onto targetDid: String, in visible: [MijiaDevice]) {
        guard draggedDid != targetDid else { return }
        var ids = visible.map(\.did)
        guard let from = ids.firstIndex(of: draggedDid),
              let to = ids.firstIndex(of: targetDid) else { return }
        ids.remove(at: from)
        ids.insert(draggedDid, at: to)
        // 可见列表之外的设备保持原相对顺序，追加在后
        let rest = deviceOrder.filter { !ids.contains($0) }
        deviceOrder = ids + rest
    }

    /// 编辑态左右箭头:与相邻设备交换位置。
    func moveDeviceBy(did: String, offset: Int, in visible: [MijiaDevice]) {
        let ids = visible.map(\.did)
        guard let from = ids.firstIndex(of: did) else { return }
        let to = from + offset
        guard ids.indices.contains(to) else { return }
        moveDevice(draggedDid: did, onto: ids[to], in: visible)
    }

    @Published var toast: ToastMessage?

    func openRoute(_ target: HubRoute) {
        activeDetailDevice = nil
        activeDetailData = nil
        route = target
    }

    func navigateBack() {
        if activeDetailDevice != nil {
            closeDeviceDetail()
        } else if route != .hub {
            route = .hub
        }
    }

    var onDockVisibilityChanged: ((Bool) -> Void)?
    var onOpenPanelRequested: (() -> Void)?

    private let bridge = MijiaBridgeClient()
    private var qrPollTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var isPanelVisible = false

    func bootstrap() {
        Task {
            do {
                try bridge.start()
                _ = try await bridge.call(method: "ping")
                await checkLoginAndLoad()
            } catch {
                viewState = .error(error.localizedDescription)
            }
        }
    }

    func shutdown() {
        qrPollTask?.cancel()
        pollTask?.cancel()
        toastTask?.cancel()
        bridge.shutdown()
    }

    func setPanelVisible(_ visible: Bool) {
        isPanelVisible = visible
        if visible {
            startBackgroundPolling()
            if case .ready = viewState {
                Task { await refreshLiveStates() }
            }
        } else {
            pollTask?.cancel()
            pollTask = nil
        }
    }

    func checkLoginAndLoad() async {
        viewState = .loading("正在检查登录状态…")
        do {
            let status = try await bridge.call(method: "login_status")
            let loggedIn = status["logged_in"] as? Bool ?? false
            userId = status["user_id"] as? String ?? ""
            if loggedIn {
                await loadDevicesAndScenes()
            } else {
                await beginQRLogin()
            }
        } catch {
            viewState = .error(error.localizedDescription)
        }
    }

    func beginQRLogin() async {
        qrPollTask?.cancel()
        viewState = .loggedOut
        qrLoginURL = nil
        qrErrorText = nil
        qrStatusText = "正在获取登录二维码…"

        do {
            let res = try await bridge.call(method: "qr_login_begin")
            if (res["refreshed"] as? Bool) == true {
                userId = res["user_id"] as? String ?? ""
                await loadDevicesAndScenes()
                return
            }
            guard let url = res["login_url"] as? String, !url.isEmpty,
                  let loginData = res["login_data"] as? [String: Any] else {
                qrErrorText = "未能生成登录二维码"
                return
            }
            qrLoginURL = url
            qrStatusText = "请使用米家 APP 扫描二维码登录"
            qrPollTask = Task {
                do {
                    let waitRes = try await bridge.call(
                        method: "qr_login_wait",
                        params: ["login_data": loginData]
                    )
                    if Task.isCancelled { return }
                    let ok = waitRes["logged_in"] as? Bool ?? false
                    if ok {
                        self.userId = waitRes["user_id"] as? String ?? ""
                        self.qrLoginURL = nil
                        await self.loadDevicesAndScenes()
                    } else {
                        self.qrErrorText = "登录未完成，请重试"
                    }
                } catch {
                    if Task.isCancelled { return }
                    self.qrErrorText = error.localizedDescription
                }
            }
        } catch {
            qrErrorText = error.localizedDescription
        }
    }

    func logout() {
        qrPollTask?.cancel()
        pollTask?.cancel()
        Task {
            do {
                _ = try await bridge.call(method: "logout")
                devices = []
                homes = []
                scenes = []
                powerStates = [:]
                metrics = [:]
                selectedSpeakerId = nil
                activeDetailDevice = nil
                activeDetailData = nil
                userId = ""
                await beginQRLogin()
            } catch {
                showToast(error.localizedDescription, isError: true)
            }
        }
    }

    func loadDevicesAndScenes() async {
        if devices.isEmpty {
            viewState = .loading("正在加载米家设备…")
        }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            async let devRes = bridge.call(method: "list_devices")
            let homeFilter: Any = selectedHome == MijiaStore.allHomes ? NSNull() : selectedHome
            async let sceneRes = bridge.call(method: "list_scenes", params: ["home_name": homeFilter])

            let devDict = try await devRes
            let sceneDict = try await sceneRes

            let parsedDevices = parseDevices(devDict["devices"] as? [[String: Any]] ?? [])
            devices = parsedDevices
            homes = devDict["homes"] as? [String] ?? []
            scenes = parseScenes(sceneDict["scenes"] as? [[String: Any]] ?? [])

            if !homes.contains(selectedHome) {
                selectedHome = MijiaStore.allHomes
            }
            if selectedSpeakerId == nil || !speakers.contains(where: { $0.did == selectedSpeakerId }) {
                selectedSpeakerId = speakers.first(where: { $0.online })?.did ?? speakers.first?.did
            }
            viewState = .ready
            await refreshLiveStates()
        } catch {
            if devices.isEmpty {
                viewState = .error(error.localizedDescription)
            } else {
                showToast("刷新失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func refreshLiveStates() async {
        let powerDids = devices.filter { $0.online && $0.canPower }.map(\.did)
        let metricDids = devices.filter { $0.online && $0.hasMetrics }.map(\.did)

        if !powerDids.isEmpty {
            if let res = try? await bridge.call(method: "power_states", params: ["dids": powerDids]),
               let rawStates = res["states"] as? [String: Any] {
                var next = powerStates
                for (did, value) in rawStates {
                    if let flag = value as? Bool {
                        next[did] = flag
                    }
                }
                powerStates = next
            }
        }
        let vacuumDids = devices.filter { $0.online && $0.category == .vacuum }.map(\.did)
        if !vacuumDids.isEmpty {
            if let res = try? await bridge.call(method: "vacuum_states", params: ["dids": vacuumDids]),
               let raw = res["states"] as? [String: String] {
                vacuumStates.merge(raw) { _, new in new }
            }
        }
        if !metricDids.isEmpty {
            if let res = try? await bridge.call(method: "read_metrics", params: ["dids": metricDids]),
               let rawMetrics = res["metrics"] as? [String: String] {
                metrics.merge(rawMetrics) { _, new in new }
            }
        }
    }

    func togglePower(for device: MijiaDevice) {
        guard device.canPower, device.online, !busyDeviceIds.contains(device.did) else { return }
        let previous = powerStates[device.did]
        let optimistic = !(previous ?? false)
        powerStates[device.did] = optimistic
        busyDeviceIds.insert(device.did)

        Task {
            defer { busyDeviceIds.remove(device.did) }
            do {
                let res: [String: Any]
                if previous != nil {
                    res = try await bridge.call(
                        method: "set_power",
                        params: ["did": device.did, "on": optimistic]
                    )
                } else {
                    res = try await bridge.call(
                        method: "toggle_power",
                        params: ["did": device.did]
                    )
                }
                if let confirmed = res["on"] as? Bool {
                    powerStates[device.did] = confirmed
                    syncOnPropertyInDetail(did: device.did, on: confirmed)
                }
            } catch {
                if let previous {
                    powerStates[device.did] = previous
                } else {
                    powerStates.removeValue(forKey: device.did)
                }
                showToast("\(device.displayName) 控制失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func vacuumToggle(for device: MijiaDevice) {
        guard device.online, !busyDeviceIds.contains(device.did) else { return }
        busyDeviceIds.insert(device.did)
        Task {
            defer { busyDeviceIds.remove(device.did) }
            do {
                let res = try await bridge.call(
                    method: "vacuum_toggle",
                    params: ["did": device.did]
                )
                showToast(res["message"] as? String ?? "已执行")
                try? await Task.sleep(for: .seconds(2))
                await refreshLiveStates()
            } catch {
                showToast("\(device.displayName) 控制失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func runDeviceAction(did: String, action: DeviceAction) {
        Task {
            do {
                _ = try await bridge.call(
                    method: "run_action",
                    params: ["did": did, "siid": action.siid, "aiid": action.aiid]
                )
                showToast("已执行：\(action.label)")
                refreshActiveDetail()
            } catch {
                showToast("执行失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func openDeviceDetail(for device: MijiaDevice) {
        guard device.hasDetail, device.online else { return }
        activeDetailDevice = device
        activeDetailData = nil
        isDetailLoading = true
        Task {
            defer { isDetailLoading = false }
            do {
                let res = try await bridge.call(method: "get_device_detail", params: ["did": device.did])
                let parsed = parseDeviceDetail(res)
                activeDetailData = parsed
                if let onProp = parsed.properties.first(where: { $0.name == "on" }),
                   case .bool(let isOn) = onProp.value {
                    powerStates[device.did] = isOn
                }
            } catch {
                activeDetailDevice = nil
                showToast("读取设备详情失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func refreshActiveDetail() {
        guard let device = activeDetailDevice else { return }
        openDeviceDetail(for: device)
    }

    func closeDeviceDetail() {
        activeDetailDevice = nil
        activeDetailData = nil
    }

    func setDeviceProperty(did: String, prop: DeviceProperty, value: PropertyValue) {
        let key = prop.id
        guard !busyPropKeys.contains(key) else { return }

        let oldValue = prop.value
        updateDetailProperty(propId: key, newValue: value)
        if prop.name == "on", case .bool(let b) = value {
            powerStates[did] = b
        }

        let rpcValue: Any
        switch value {
        case .bool(let b):
            rpcValue = b
        case .number(let n):
            rpcValue = prop.type == "float" ? n : Int(n.rounded())
        case .text(let s):
            rpcValue = s
        }

        busyPropKeys.insert(key)
        Task {
            defer { busyPropKeys.remove(key) }
            do {
                _ = try await bridge.call(
                    method: "set_device_prop",
                    params: [
                        "did": did,
                        "siid": prop.siid,
                        "piid": prop.piid,
                        "value": rpcValue
                    ]
                )
            } catch {
                updateDetailProperty(propId: key, newValue: oldValue)
                if prop.name == "on" {
                    if case .bool(let oldB) = oldValue {
                        powerStates[did] = oldB
                    }
                }
                showToast("\(prop.label) 设置失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func updateDetailProperty(propId: String, newValue: PropertyValue?) {
        guard var data = activeDetailData,
              let idx = data.properties.firstIndex(where: { $0.id == propId }) else { return }
        data.properties[idx].value = newValue
        activeDetailData = data
    }

    private func syncOnPropertyInDetail(did: String, on: Bool) {
        guard var data = activeDetailData, data.did == did,
              let idx = data.properties.firstIndex(where: { $0.name == "on" }) else { return }
        data.properties[idx].value = .bool(on)
        activeDetailData = data
    }

    func handleDeepLink(_ url: URL) {
        guard url.scheme == "homepulse" || url.scheme == "mijiabar" else { return }
        let action = url.host ?? ""
        let targetDid = url.pathComponents.dropFirst().first ?? ""

        switch action {
        case "open":
            route = .hub
            onOpenPanelRequested?()
        case "mijia":
            openRoute(.mijia)
            onOpenPanelRequested?()
        case "toggle":
            if let dev = devices.first(where: { $0.did == targetDid }) {
                togglePower(for: dev)
            } else {
                onOpenPanelRequested?()
            }
        case "device":
            openRoute(.mijia)
            onOpenPanelRequested?()
            if let dev = devices.first(where: { $0.did == targetDid }) {
                openDeviceDetail(for: dev)
            }
        default:
            onOpenPanelRequested?()
        }
    }

    func runScene(_ scene: MijiaScene) {
        guard !busySceneIds.contains(scene.id) else { return }
        busySceneIds.insert(scene.id)
        Task {
            defer { busySceneIds.remove(scene.id) }
            do {
                _ = try await bridge.call(
                    method: "run_scene",
                    params: ["scene_id": scene.sceneId, "home_id": scene.homeId]
                )
                showToast("已执行「\(scene.name)」")
            } catch {
                showToast("执行「\(scene.name)」失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func sendSpeakerCommand(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let did = selectedSpeakerId else { return }
        Task {
            do {
                _ = try await bridge.call(
                    method: "speaker_command",
                    params: ["did": did, "text": trimmed]
                )
                showToast("已发送指令：\(trimmed)")
            } catch {
                showToast("语音指令失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func showToast(_ text: String, isError: Bool = false) {
        toastTask?.cancel()
        toast = ToastMessage(text: text, isError: isError)
        toastTask = Task {
            try? await Task.sleep(for: .seconds(isError ? 3.5 : 2.2))
            if !Task.isCancelled {
                toast = nil
            }
        }
    }

    var scopedDevices: [MijiaDevice] {
        devices.filter { selectedHome == MijiaStore.allHomes || $0.homeName == selectedHome }
    }

    var availableTabs: [String] {
        var rooms: [String] = []
        var seen = Set<String>()
        for dev in scopedDevices where !seen.contains(dev.roomName) {
            seen.insert(dev.roomName)
            rooms.append(dev.roomName)
        }
        return [MijiaStore.allRooms, MijiaStore.scenesTab] + rooms
    }

    var filteredDevices: [MijiaDevice] {
        if selectedTab == MijiaStore.scenesTab { return [] }
        return ordered(scopedDevices.filter {
            selectedTab == MijiaStore.allRooms || $0.roomName == selectedTab
        })
    }

    var filteredScenes: [MijiaScene] {
        scenes.filter { selectedHome == MijiaStore.allHomes || $0.homeName == selectedHome || $0.homeName.isEmpty }
    }

    var speakers: [MijiaDevice] {
        devices.filter(\.isSpeaker)
    }

    private func startBackgroundPolling() {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled && isPanelVisible {
                try? await Task.sleep(for: .seconds(6))
                if Task.isCancelled || !isPanelVisible { break }
                if case .ready = viewState {
                    await refreshLiveStates()
                }
            }
        }
    }

    private func parseDevices(_ rawList: [[String: Any]]) -> [MijiaDevice] {
        rawList.compactMap { item in
            guard let did = item["did"] as? String else { return nil }
            let rawLight = item["light_props"] as? [String: [String: Any]] ?? [:]
            var lightProps: [String: NumericRange] = [:]
            for (k, v) in rawLight {
                lightProps[k] = NumericRange(
                    min: v["min"] as? Int ?? 1,
                    max: v["max"] as? Int ?? 100,
                    step: v["step"] as? Int ?? 1
                )
            }
            return MijiaDevice(
                did: did,
                name: item["name"] as? String ?? did,
                model: item["model"] as? String ?? "",
                homeName: item["home_name"] as? String ?? "未知",
                roomName: item["room_name"] as? String ?? "未分配",
                online: item["online"] as? Bool ?? false,
                specType: item["spec_type"] as? String ?? "",
                category: DeviceCategory(rawValue: item["category"] as? String ?? "other") ?? .other,
                canPower: item["can_power"] as? Bool ?? false,
                isLight: item["is_light"] as? Bool ?? false,
                hasLightControls: item["has_light_controls"] as? Bool ?? false,
                hasDetail: item["has_detail"] as? Bool ?? false,
                lightProps: lightProps,
                isSpeaker: item["is_speaker"] as? Bool ?? false,
                hasMetrics: item["has_metrics"] as? Bool ?? false,
                switchChannels: item["switch_channels"] as? [String] ?? []
            )
        }
    }

    private func parseScenes(_ rawList: [[String: Any]]) -> [MijiaScene] {
        rawList.compactMap { item in
            guard let sceneId = item["scene_id"] as? String, !sceneId.isEmpty else { return nil }
            return MijiaScene(
                sceneId: sceneId,
                name: item["name"] as? String ?? "未命名场景",
                homeId: item["home_id"] as? String ?? "",
                homeName: item["home_name"] as? String ?? ""
            )
        }
    }

    private func parseDeviceDetail(_ res: [String: Any]) -> DeviceDetailData {
        let rawProps = res["properties"] as? [[String: Any]] ?? []
        let props: [DeviceProperty] = rawProps.compactMap { p in
            guard let name = p["name"] as? String,
                  let siid = p["siid"] as? Int,
                  let piid = p["piid"] as? Int else { return nil }
            let type = p["type"] as? String ?? ""
            let rawRange = p["range"] as? [Any]
            let range: NumericRange?
            if let r = rawRange, r.count >= 2,
               let minVal = (r[0] as? NSNumber)?.intValue,
               let maxVal = (r[1] as? NSNumber)?.intValue,
               minVal < maxVal {
                let stepVal = r.count > 2 ? (r[2] as? NSNumber)?.intValue ?? 1 : 1
                range = NumericRange(min: minVal, max: maxVal, step: max(1, stepVal))
            } else {
                range = nil
            }
            let rawVList = p["value_list"] as? [[String: Any]] ?? []
            let valueList: [DevicePropOption] = rawVList.compactMap { opt in
                guard let vNum = opt["value"] as? NSNumber,
                      let label = opt["label"] as? String else { return nil }
                return DevicePropOption(value: vNum.intValue, label: label)
            }
            let parsedValue: PropertyValue?
            let rawVal = p["value"]
            if rawVal == nil || rawVal is NSNull {
                parsedValue = nil
            } else if type == "bool", let num = rawVal as? NSNumber {
                parsedValue = .bool(num.boolValue)
            } else if let num = rawVal as? NSNumber {
                parsedValue = .number(num.doubleValue)
            } else if let str = rawVal as? String {
                parsedValue = .text(str)
            } else {
                parsedValue = nil
            }
            return DeviceProperty(
                name: name,
                label: p["label"] as? String ?? name,
                siid: siid,
                piid: piid,
                type: type,
                readable: p["readable"] as? Bool ?? false,
                writable: p["writable"] as? Bool ?? false,
                value: parsedValue,
                range: range,
                valueList: valueList
            )
        }
        let rawActions = res["actions"] as? [[String: Any]] ?? []
        let actions: [DeviceAction] = rawActions.compactMap { a in
            guard let name = a["name"] as? String,
                  let siid = a["siid"] as? Int,
                  let aiid = a["aiid"] as? Int else { return nil }
            return DeviceAction(
                name: name,
                label: a["label"] as? String ?? name,
                siid: siid,
                aiid: aiid
            )
        }
        return DeviceDetailData(
            did: res["did"] as? String ?? "",
            name: res["name"] as? String ?? "",
            model: res["model"] as? String ?? "",
            properties: props,
            actions: actions
        )
    }
}
