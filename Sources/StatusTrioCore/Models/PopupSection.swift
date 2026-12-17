import Foundation

enum PopupSection: String, CaseIterable, Identifiable, Sendable {
    case menuBarTray
    case battery
    case quickActions
    case network
    case vpn
    case bluetooth
    case volume
    case brightness
    case audioInput
    case inputSource
    case hardwareMonitor

    var id: Self { self }

    var titleKey: LocalizationKey {
        switch self {
        case .menuBarTray: .settingsPopupOrderMenuBarTray
        case .battery: .settingsPopupOrderBattery
        case .quickActions: .settingsPopupOrderQuickActions
        case .network: .settingsPopupOrderNetwork
        case .vpn: .vpnTitle
        case .bluetooth: .bluetoothTitle
        case .volume: .settingsPopupOrderVolume
        case .brightness: .settingsPopupOrderBrightness
        case .audioInput: .settingsPopupOrderAudioInput
        case .inputSource: .settingsPopupOrderInputSource
        case .hardwareMonitor: .hardwareMonitorTitle
        }
    }

    var systemImage: String {
        switch self {
        case .menuBarTray: SymbolFallback.name("menubar.rectangle", "rectangle.topthird.inset.filled")
        case .battery: SymbolFallback.name("battery.100percent", "battery.100")
        case .quickActions: "square.grid.2x2"
        case .network: "wifi"
        case .vpn: "lock.shield"
        case .bluetooth: "antenna.radiowaves.left.and.right"
        case .volume: "speaker.wave.2"
        case .brightness: SymbolFallback.name("sun.max", "sun.max")
        case .audioInput: "mic"
        case .inputSource: "keyboard"
        case .hardwareMonitor: "cpu"
        }
    }
}
