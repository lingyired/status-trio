import AppKit
import Foundation

@MainActor
enum IconPresentationResourceResolver {
    static let availableBluetoothAudioIconChoices = BluetoothAudioIconChoice.availableChoices(
        isSymbolAvailable: SymbolFallback.isAvailable
    )

    static func inputs(
        snapshot: StatusSnapshot,
        inputSource: InputSourceDescriptor? = nil,
        systemPower: SystemPowerSample? = nil,
        isHighPowerMode: Bool = false,
        runtimeOptions: IconPresentationRuntimeOptions? = nil,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
        isSymbolAvailable: (String) -> Bool = SymbolFallback.isAvailable
    ) -> IconPresentationInputs {
        let resolvedInputSource = inputSource?.resolvedForDrawing(fileExists: fileExists)
        guard let device = snapshot.volume.currentDevice else {
            return IconPresentationInputs(
                snapshot: snapshot,
                audioIcon: nil,
                inputSource: resolvedInputSource,
                runtimeOptions: runtimeOptions,
                systemPower: systemPower,
                isHighPowerMode: isHighPowerMode,
                bottomIndicatorSource: runtimeOptions?.bottomIndicatorSource ?? .volume,
                bottomIndicatorMetric: runtimeOptions?.bottomIndicatorMetric ?? .cpuUsage,
                centerMetric: runtimeOptions?.connectionCenterMetric ?? .cpuUsage,
                bottomIndicatorStyle: runtimeOptions?.bottomIndicatorStyle ?? .dots
            )
        }

        let source: IconSymbolSource
        if let iconURL = device.iconURL, fileExists(iconURL) {
            source = .image(url: iconURL, fallbackSymbol: "headphones")
        } else {
            let kind = AudioOutputDeviceIcon.kind(for: device)
            let host = HostMacKind(deviceName: device.name)
            let symbol = AudioOutputDeviceIcon.symbolName(for: kind, host: host, isSymbolAvailable: isSymbolAvailable)
            source = .symbol(name: symbol, variableValue: nil, fallback: "headphones")
        }
        return IconPresentationInputs(
            snapshot: snapshot,
            audioIcon: source,
            inputSource: resolvedInputSource,
            runtimeOptions: runtimeOptions,
            systemPower: systemPower,
            isHighPowerMode: isHighPowerMode,
            bottomIndicatorSource: runtimeOptions?.bottomIndicatorSource ?? .volume,
            bottomIndicatorMetric: runtimeOptions?.bottomIndicatorMetric ?? .cpuUsage,
            centerMetric: runtimeOptions?.connectionCenterMetric ?? .cpuUsage,
            bottomIndicatorStyle: runtimeOptions?.bottomIndicatorStyle ?? .dots
        )
    }
}
