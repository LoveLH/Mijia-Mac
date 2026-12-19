import Foundation

struct MijiaDevice: Identifiable, Equatable {
    let did: String
    let name: String
    let model: String
    let homeName: String
    let roomName: String
    let online: Bool
    let specType: String
    let category: DeviceCategory
    let canPower: Bool
    let isLight: Bool
    let hasLightControls: Bool
    let hasDetail: Bool
    let lightProps: [String: NumericRange]
    let isSpeaker: Bool
    let hasMetrics: Bool
    let switchChannels: [String]

    var id: String { did }

    var displayName: String {
        if !switchChannels.isEmpty && !name.hasSuffix("面板") {
            return "\(name)面板"
        }
        return name
    }
}

struct NumericRange: Equatable {
    let min: Int
    let max: Int
    let step: Int
}

enum DeviceCategory: String {
    case light
    case ac
    case plug
    case `switch`
    case fan
    case purifier
    case speaker
    case sensor
    case camera
    case curtain
    case heater
    case vacuum
    case other

    var sfSymbol: String {
        switch self {
        case .light: return "lightbulb.fill"
        case .ac: return "air.conditioner.horizontal.fill"
        case .plug: return "powerplug.fill"
        case .switch: return "switch.2"
        case .fan: return "fan.fill"
        case .purifier: return "aqi.medium"
        case .speaker: return "homepod.mini.fill"
        case .sensor: return "thermometer.medium"
        case .camera: return "video.fill"
        case .curtain: return "curtains.closed"
        case .heater: return "flame.fill"
        case .vacuum: return "fanblades.fill"
        case .other: return "cube.fill"
        }
    }
}

struct MijiaScene: Identifiable, Equatable {
    let sceneId: String
    let name: String
    let homeId: String
    let homeName: String

    var id: String { "\(homeId)-\(sceneId)" }
}

struct LightPropValue: Equatable {
    var value: Int
    let min: Int
    let max: Int
    let step: Int
}

struct LightState: Equatable {
    let did: String
    var isOn: Bool?
    var brightness: LightPropValue?
    var colorTemperature: LightPropValue?
}

struct DevicePropOption: Identifiable, Equatable {
    let value: Int
    let label: String

    var id: Int { value }
}

enum PropertyValue: Equatable {
    case bool(Bool)
    case number(Double)
    case text(String)
}

struct DeviceProperty: Identifiable, Equatable {
    let name: String
    let label: String
    let siid: Int
    let piid: Int
    let type: String
    let readable: Bool
    let writable: Bool
    var value: PropertyValue?
    let range: NumericRange?
    let valueList: [DevicePropOption]

    var id: String { "\(siid)-\(piid)-\(name)" }
}

struct DeviceAction: Identifiable, Equatable {
    let name: String
    let label: String
    let siid: Int
    let aiid: Int

    var id: String { "\(siid)-\(aiid)-\(name)" }
}

struct DeviceDetailData: Equatable {
    let did: String
    let name: String
    let model: String
    var properties: [DeviceProperty]
    var actions: [DeviceAction] = []
}

enum AppViewState: Equatable {
    case loading(String)
    case loggedOut
    case ready
    case error(String)
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}
