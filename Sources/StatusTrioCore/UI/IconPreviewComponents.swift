import AppKit
import SwiftUI

/// The single mapping entry point shared by settings and guide artwork.
@MainActor
enum IconPreviewScene {
    static func make(
        snapshot: StatusSnapshot,
        configuration: IconPresentationConfiguration,
        inputSource: InputSourceDescriptor? = nil,
        systemPower: SystemPowerSample? = nil,
        isHighPowerMode: Bool = false,
        bottomIndicatorSource: BottomIndicatorSource = .volume
    ) -> IconSceneState {
        var inputs = IconPresentationResourceResolver.inputs(
            snapshot: snapshot,
            inputSource: inputSource,
            systemPower: systemPower,
            isHighPowerMode: isHighPowerMode
        )
        inputs.bottomIndicatorSource = bottomIndicatorSource
        let scene = IconPresentationMapper.scene(
            inputs: inputs,
            configuration: configuration
        )
        guard configuration.connection.centerSource == .hardwareMetric else { return scene }
        // The numeric hardware centre is drawn by the hardware-monitor plugin,
        // which the legacy preview projection cannot reach. Overlay the
        // representative reading on the rest of the preview scene so the settings
        // cards and the guide never show an empty middle.
        return IconSceneState(
            outerRing: scene.outerRing,
            center: representativeHardwareCenter(
                metric: configuration.connection.centerMetric,
                scale: configuration.connection.wifiScale
            ),
            footer: scene.footer,
            statusColors: scene.statusColors,
            bluetoothIconColor: scene.bluetoothIconColor,
            bottomIndicatorSource: scene.bottomIndicatorSource
        )
    }

    /// The middle reading a settings preview draws for `.hardwareMetric`.
    ///
    /// It uses the same deterministic samples as the icon designer's hardware
    /// ring preview, so every settings surface shows the same representative
    /// number for a given metric.
    static func representativeHardwareCenter(
        metric: HardwareMonitorMetric,
        scale: Double
    ) -> CenterState {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let preview = IconPreviewSampleValues().hardwareMonitor
        func measured(_ value: Double, _ unit: HardwareMetricUnit,
                      _ source: HardwareMetricSource = .smc) -> HardwareMetricSample {
            HardwareMetricSample(value: value, unit: unit, sampledAt: now,
                                 source: source, availability: .measured)
        }
        var snapshot = HardwareMetricsSnapshot()
        snapshot.samples[.cpuUsage] = measured(preview.cpuUsage, .percent, .mach)
        snapshot.samples[.gpuUsage] = measured(preview.gpuUsage, .percent, .ioAccelerator)
        snapshot.samples[.memoryUsage] = measured(preview.memoryUsage, .percent, .mach)
        snapshot.memoryPressure = MemoryPressureReading(
            level: .normal,
            percent: preview.memoryPressurePercent,
            sampledAt: now
        )
        snapshot.samples[.cpuTemperature] = measured(preview.cpuTemperature, .celsius)
        snapshot.samples[.gpuTemperature] = measured(48, .celsius)
        snapshot.samples[.batteryTemperature] = measured(preview.batteryTemperature, .celsius)
        snapshot.samples[.fanRPM(index: 0)] = HardwareMetricSample(
            value: preview.fanRPM, unit: .rpm, sampledAt: now, source: .smc,
            availability: .measured,
            metadata: .init(maximum: preview.fanMaximumRPM))
        snapshot.fanCount = 1
        snapshot.samples[.networkDownload] = measured(12_500_000, .bytesPerSecond, .network)
        snapshot.samples[.networkUpload] = measured(2_400_000, .bytesPerSecond, .network)
        let auxiliary: [HardwareMonitorMetric: HardwareMetricSample] = [
            .volume: measured(62, .percent, .mach),
            .wifiSignal: measured(80, .percent, .mach),
            .batteryLevel: measured(76, .percent, .mach),
        ]
        return HardwareRingMapper.centerValueState(
            metric: metric,
            snapshot: snapshot,
            configuration: HardwareRingConfiguration(),
            metricColors: [:],
            auxiliarySamples: auxiliary,
            now: now,
            scale: scale
        )
    }

    static func make(
        status: MenuBarStatus,
        configuration: IconPresentationConfiguration,
        inputSource: InputSourceDescriptor? = nil,
        systemPower: SystemPowerSample? = nil,
        isHighPowerMode: Bool = false,
        bottomIndicatorSource: BottomIndicatorSource = .volume
    ) -> IconSceneState {
        make(
            snapshot: snapshot(from: status),
            configuration: configuration,
            inputSource: inputSource,
            systemPower: systemPower,
            isHighPowerMode: isHighPowerMode,
            bottomIndicatorSource: bottomIndicatorSource
        )
    }

    static func snapshot(from status: MenuBarStatus) -> StatusSnapshot {
        StatusSnapshot(
            battery: status.battery,
            wifi: status.wifi,
            connection: status.connection,
            volume: VolumeStatus(
                scalar: status.volume.scalar,
                isMuted: status.volume.isMuted,
                deviceName: status.volume.deviceName,
                currentDevice: status.volume.currentDevice
            )
        )
    }
}

/// Reusable menu bar simulation used by Settings and the icon guide.
struct MenuBarPreviewBar<TrailingAccessory: View>: View {
    let status: MenuBarStatus
    var iconSize: CGFloat = 24
    var batteryOptions: BatteryIconOptions = .standard
    var connectionOptions: ConnectionIconOptions = .standard
    var volumeOptions: VolumeIconOptions = .standard
    var bluetoothAudioOptions: BluetoothAudioIconOptions = .standard
    /// The main icon's ring outline, so the settings bar preview matches what
    /// the live menu-bar item draws.
    var iconShape: IconRingShape = .circle
    var isDarkBackground = true
    var phase: ChargingEffectPhase?
    var showsChargingEffect = true
    var highlightedPart: IconGuidePart?
    var highlightOpacity: Double = 1
    /// Live input source for previews that mirror the current centre-slot
    /// choice; static guide artwork leaves it `nil`.
    var inputSource: InputSourceDescriptor?
    /// The live High Power Mode state, so a preview can show its ring colour.
    var isHighPowerMode = false
    /// The bottom indicator source/style, so the settings preview reflects the
    /// chosen quantity (volume / Wi-Fi / battery / hardware metric) instead of
    /// always drawing the volume bar.
    var bottomIndicatorSource: BottomIndicatorSource = .volume
    var bottomIndicatorMetric: BottomIndicatorMetric = .cpuUsage
    var bottomIndicatorMetricColor: IconRGBA? = nil
    var bottomIndicatorPressureColors = HardwareRingColorConfiguration()
    var bottomIndicatorStyle: VolumeDisplayStyle? = nil
    /// Optional content placed immediately before the live status icon, e.g. a
    /// custom menu-bar instance preview.
    var leadingAccessory: (() -> AnyView)?
    /// Replaces the single live status icon when set, e.g. the App Icon page's
    /// multi-icon strip. The caller draws its own thumbnails; the bar's own
    /// scene (and its representative 60% metric footer) is only resolved by the
    /// single-icon branch.
    var statusIconContent: (() -> AnyView)?
    /// Rendered after `rightContext` inside the same `HStack`, so a caller's
    /// control takes part in the bar's standard 14 pt element spacing instead of
    /// needing a reserved trailing inset that its localized width cannot match.
    var trailingAccessory: () -> TrailingAccessory

    var scene: IconSceneState {
        let base = IconPreviewScene.make(
            status: status,
            configuration: IconPresentationConfiguration(
                battery: batteryOptions,
                connection: connectionOptions,
                volume: VolumeIconOptions(
                    displayStyle: bottomIndicatorStyle ?? volumeOptions.displayStyle,
                    ringStrokeScale: volumeOptions.ringStrokeScale),
                bluetooth: bluetoothAudioOptions,
                iconShape: iconShape
            ),
            inputSource: inputSource,
            isHighPowerMode: isHighPowerMode,
            bottomIndicatorSource: bottomIndicatorSource
        )
        let resolved: IconSceneState
        if bottomIndicatorSource == .metric {
            // The legacy preview mapper has no hardware samples; draw the metric
            // bar from the representative helper over the same ring + centre.
            let style = bottomIndicatorStyle ?? volumeOptions.displayStyle
            resolved = IconSceneState(
                outerRing: base.outerRing,
                center: base.center,
                footer: BottomIndicatorMetricPreview.footerBar(
                    metric: bottomIndicatorMetric,
                    style: style,
                    strokeScale: volumeOptions.ringStrokeScale,
                    baseColor: bottomIndicatorMetricColor,
                    pressureColors: bottomIndicatorPressureColors),
                statusColors: base.statusColors,
                bluetoothIconColor: base.bluetoothIconColor,
                bottomIndicatorSource: .metric
            )
        } else {
            resolved = base
        }
        return resolved.withChargingEffectEnabled(showsChargingEffect)
    }

    init(
        status: MenuBarStatus,
        iconSize: CGFloat = 24,
        batteryOptions: BatteryIconOptions = .standard,
        connectionOptions: ConnectionIconOptions = .standard,
        volumeOptions: VolumeIconOptions = .standard,
        bluetoothAudioOptions: BluetoothAudioIconOptions = .standard,
        iconShape: IconRingShape = .circle,
        isDarkBackground: Bool = true,
        highlightedPart: IconGuidePart? = nil,
        highlightOpacity: Double = 1,
        phase: ChargingEffectPhase? = nil,
        showsChargingEffect: Bool = true,
        inputSource: InputSourceDescriptor? = nil,
        isHighPowerMode: Bool = false,
        bottomIndicatorSource: BottomIndicatorSource = .volume,
        bottomIndicatorMetric: BottomIndicatorMetric = .cpuUsage,
        bottomIndicatorMetricColor: IconRGBA? = nil,
        bottomIndicatorPressureColors: HardwareRingColorConfiguration = HardwareRingColorConfiguration(),
        bottomIndicatorStyle: VolumeDisplayStyle? = nil,
        leadingAccessory: (() -> AnyView)? = nil,
        statusIconContent: (() -> AnyView)? = nil,
        @ViewBuilder trailingAccessory: @escaping () -> TrailingAccessory
    ) {
        self.status = status
        self.iconSize = iconSize
        self.batteryOptions = batteryOptions
        self.connectionOptions = connectionOptions
        self.volumeOptions = volumeOptions
        self.bluetoothAudioOptions = bluetoothAudioOptions
        self.iconShape = iconShape
        self.isDarkBackground = isDarkBackground
        self.highlightedPart = highlightedPart
        self.highlightOpacity = highlightOpacity
        self.phase = phase
        self.showsChargingEffect = showsChargingEffect
        self.inputSource = inputSource
        self.isHighPowerMode = isHighPowerMode
        self.bottomIndicatorSource = bottomIndicatorSource
        self.bottomIndicatorMetric = bottomIndicatorMetric
        self.bottomIndicatorMetricColor = bottomIndicatorMetricColor
        self.bottomIndicatorPressureColors = bottomIndicatorPressureColors
        self.bottomIndicatorStyle = bottomIndicatorStyle
        self.leadingAccessory = leadingAccessory
        self.statusIconContent = statusIconContent
        self.trailingAccessory = trailingAccessory
    }

    var body: some View {
        ZStack {
            backdrop

            HStack(spacing: 14) {
                leftContext

                Spacer(minLength: 16)

                if let leadingAccessory {
                    leadingAccessory()
                }

                if let statusIconContent {
                    statusIconContent()
                } else {
                    ZStack {
                        Image(nsImage: StatusIconPreviewCache.shared.image(
                            scene: scene,
                            size: iconSize,
                            scale: NSScreen.main?.backingScaleFactor ?? 2,
                            appearance: NSAppearance(
                                named: isDarkBackground ? .darkAqua : .aqua
                            ),
                            phase: phase
                        ) ?? NSImage(size: NSSize(width: iconSize, height: iconSize)))

                        if let highlightedPart {
                            StatusIconPartHighlight(
                                part: highlightedPart,
                                volumeDisplayStyle: volumeOptions.displayStyle,
                                lineWidth: max(2.5, iconSize * 0.075)
                            )
                            .frame(width: iconSize, height: iconSize)
                            .opacity(highlightOpacity)
                        }
                    }
                    .frame(width: iconSize, height: iconSize)
                    .accessibilityHidden(true)
                }

                rightContext

                // The no-accessory initializer has to stay layout-neutral on
                // every supported macOS release, and a stack's spacing for
                // `EmptyView` is not a documented guarantee, so the `EmptyView`
                // specialization contributes no stack child at all.
                if TrailingAccessory.self != EmptyView.self {
                    trailingAccessory()
                }
            }
            .padding(.horizontal, 14)
        }
        .frame(height: 40)
    }

    private var backdrop: some View {
        MenuBarPreviewBackdrop(isDarkBackground: isDarkBackground, cornerRadius: 10)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isDarkBackground
                            ? Color.white.opacity(0.12)
                            : Color.black.opacity(0.08),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.08), radius: 6, x: 0, y: 2)
    }

    private var leftContext: some View {
        HStack(spacing: 6) {
            Image(systemName: "apple.logo")
                .font(.system(size: 12, weight: .medium))
            Text(verbatim: "Finder")
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(
            isDarkBackground
                ? Color.white.opacity(0.75)
                : Color.black.opacity(0.75)
        )
    }

    private var rightContext: some View {
        HStack(spacing: 6) {
            Image(systemName: "switch.2")
                .font(.system(size: 10))
            Text(verbatim: "9:41")
                .font(.system(size: 12, weight: .medium, design: .rounded))
        }
        .foregroundStyle(
            isDarkBackground
                ? Color.white.opacity(0.65)
                : Color.black.opacity(0.65)
        )
    }
}

/// A bar with no trailing accessory, for callers such as the icon guide that
/// only simulate the menu bar itself.
extension MenuBarPreviewBar where TrailingAccessory == EmptyView {
    init(
        status: MenuBarStatus,
        iconSize: CGFloat = 24,
        batteryOptions: BatteryIconOptions = .standard,
        connectionOptions: ConnectionIconOptions = .standard,
        volumeOptions: VolumeIconOptions = .standard,
        bluetoothAudioOptions: BluetoothAudioIconOptions = .standard,
        iconShape: IconRingShape = .circle,
        isDarkBackground: Bool = true,
        highlightedPart: IconGuidePart? = nil,
        highlightOpacity: Double = 1,
        phase: ChargingEffectPhase? = nil,
        showsChargingEffect: Bool = true,
        inputSource: InputSourceDescriptor? = nil
    ) {
        self.init(
            status: status,
            iconSize: iconSize,
            batteryOptions: batteryOptions,
            connectionOptions: connectionOptions,
            volumeOptions: volumeOptions,
            bluetoothAudioOptions: bluetoothAudioOptions,
            isDarkBackground: isDarkBackground,
            highlightedPart: highlightedPart,
            highlightOpacity: highlightOpacity,
            phase: phase,
            showsChargingEffect: showsChargingEffect,
            inputSource: inputSource,
            trailingAccessory: { EmptyView() }
        )
    }
}

/// Reusable Dock simulation with the real Dock icon artwork centered among
/// native macOS app icons.
struct DockPreviewBar: View {
    let status: MenuBarStatus
    var batteryOptions: BatteryIconOptions = .standard
    var connectionOptions: ConnectionIconOptions = .standard
    var volumeOptions: VolumeIconOptions = .standard
    var bluetoothAudioOptions: BluetoothAudioIconOptions = .standard
    var iconShape: IconRingShape = .circle
    var backgroundStyle: DockIconBackgroundStyle = .dark
    var isDarkBackground = true
    var statusIconSize: CGFloat = 56
    var highlightedPart: IconGuidePart?
    var highlightOpacity: Double = 1
    var inputSource: InputSourceDescriptor? = nil

    var body: some View {
        HStack(spacing: 12) {
            MacAppIcon(
                bundleIdentifier: "com.apple.finder",
                fallbackSymbol: "face.smiling.fill",
                size: statusIconSize * 0.64
            )
            MacAppIcon(
                bundleIdentifier: "com.apple.Safari",
                fallbackSymbol: "safari.fill",
                size: statusIconSize * 0.64
            )

            DockIconTile(
                status: status,
                batteryOptions: batteryOptions,
                connectionOptions: connectionOptions,
                volumeOptions: volumeOptions,
                iconShape: iconShape,
                backgroundStyle: backgroundStyle,
                size: statusIconSize,
                highlightedPart: highlightedPart,
                highlightOpacity: highlightOpacity,
                inputSource: inputSource
            )

            MacAppIcon(
                bundleIdentifier: "com.apple.MobileSMS",
                fallbackSymbol: "message.fill",
                size: statusIconSize * 0.64
            )
            MacAppIcon(
                bundleIdentifier: "com.apple.mail",
                fallbackSymbol: "envelope.fill",
                size: statusIconSize * 0.64
            )
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    isDarkBackground
                        ? Color.black.opacity(0.42)
                        : Color.white.opacity(0.62)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    isDarkBackground
                        ? Color.white.opacity(0.16)
                        : Color.black.opacity(0.10),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(0.16), radius: 8, x: 0, y: 3)
    }
}

private struct MacAppIcon: View {
    let bundleIdentifier: String
    let fallbackSymbol: String
    let size: CGFloat

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: fallbackSymbol)
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.18)
                    .foregroundStyle(.white)
                    .background(
                        LinearGradient(
                            colors: [
                                Color.accentColor,
                                Color.accentColor.opacity(0.62)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .frame(width: size, height: size)
        .shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1)
        .accessibilityHidden(true)
    }

    private var icon: NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: bundleIdentifier
        ) else {
            return nil
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

/// Real Dock artwork at an arbitrary preview size.
struct DockIconTile: View {
    let status: MenuBarStatus
    var batteryOptions: BatteryIconOptions = .standard
    var connectionOptions: ConnectionIconOptions = .standard
    var volumeOptions: VolumeIconOptions = .standard
    var bluetoothAudioOptions: BluetoothAudioIconOptions = .standard
    var iconShape: IconRingShape = .circle
    var backgroundStyle: DockIconBackgroundStyle = .dark
    var size: CGFloat = 44
    var highlightedPart: IconGuidePart?
    var highlightOpacity: Double = 1
    /// Live input source for previews that mirror the current centre-slot
    /// choice; static guide artwork leaves it `nil`.
    var inputSource: InputSourceDescriptor? = nil
    /// Static power sample so the guide can illustrate the power centre slot.
    var systemPower: SystemPowerSample? = nil
    /// Injected by tests; the app shares one bounded cache.
    var previewCache: DockIconPreviewCache? = nil

    /// The raster length this tile's on-screen size needs, never the Dock's.
    var pixelLength: Int {
        DockIconPreviewMetrics.pixelLength(forPointSize: size)
    }

    /// What the tile draws, identified exactly like the Dock path identifies its
    /// own rasters. A body evaluation only looks this up.
    @MainActor
    var renderKey: DockIconRenderKey {
        DockIconRenderKey(
            scene: previewScene,
            backgroundStyle: backgroundStyle,
            pixelLength: pixelLength
        )
    }

    @MainActor
    private var previewScene: IconSceneState {
        IconPreviewScene.make(
            status: status,
            configuration: IconPresentationConfiguration(
                battery: batteryOptions,
                connection: connectionOptions,
                volume: volumeOptions,
                bluetooth: bluetoothAudioOptions,
                iconShape: iconShape
            ),
            inputSource: inputSource,
            systemPower: systemPower
        )
    }

    /// The single place this tile resolves its bitmap.
    @MainActor
    var previewImage: NSImage? {
        let cache = previewCache ?? DockIconPreviewCache.shared
        return cache.image(for: renderKey) {
            DockIconRenderer.image(
                scene: previewScene,
                backgroundStyle: backgroundStyle,
                pixelLength: pixelLength
            )
        }
    }

    var body: some View {
        ZStack {
            if let image = previewImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(Color.secondary.opacity(0.15))
            }

            if let highlightedPart {
                let glyphFrame = DockIconGlyphLayout.frame(
                    in: CGRect(x: 0, y: 0, width: size, height: size)
                )
                StatusIconPartHighlight(
                    part: highlightedPart,
                    volumeDisplayStyle: volumeOptions.displayStyle,
                    lineWidth: max(3, size * 0.07)
                )
                .frame(width: glyphFrame.width, height: glyphFrame.height)
                .position(x: glyphFrame.midX, y: glyphFrame.midY)
                .opacity(highlightOpacity)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Production geometry overlaid at a larger optical weight for onboarding.
struct StatusIconPartHighlight: View {
    let part: IconGuidePart
    let volumeDisplayStyle: VolumeDisplayStyle
    var lineWidth: CGFloat

    var body: some View {
        StatusIconPartShape(
            part: part,
            volumeDisplayStyle: volumeDisplayStyle
        )
        .stroke(
            Color.accentColor,
            style: StrokeStyle(
                lineWidth: lineWidth,
                lineCap: .round,
                lineJoin: .round
            )
        )
        .shadow(
            color: Color.accentColor.opacity(0.75),
            radius: lineWidth * 0.9
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct StatusIconPartShape: Shape {
    let part: IconGuidePart
    let volumeDisplayStyle: VolumeDisplayStyle

    func path(in rect: CGRect) -> Path {
        let source: Path = switch part {
        case .battery:
            Path(StatusIconGeometry.batteryTrack())
        case .network:
            Path(
                roundedRect: CGRect(x: 31.5, y: 34.4, width: 56, height: 56),
                cornerRadius: 17
            )
        case .volume:
            volumePath
        }

        let scale = min(
            rect.width / StatusIconGeometry.canvas.width,
            rect.height / StatusIconGeometry.canvas.height
        )
        let transform = CGAffineTransform(
            a: scale,
            b: 0,
            c: 0,
            d: scale,
            tx: rect.minX
                + (rect.width - StatusIconGeometry.canvas.width * scale) / 2,
            ty: rect.minY
                + (rect.height - StatusIconGeometry.canvas.height * scale) / 2
        )
        return source.applying(transform)
    }

    private var volumePath: Path {
        switch volumeDisplayStyle {
        case .arc:
            return Path(StatusIconGeometry.volumeArcTrack())
        case .dots:
            var path = Path()
            for point in StatusIconGeometry.volumeDots() {
                path.addEllipse(
                    in: CGRect(
                        x: point.x - 8,
                        y: point.y - 8,
                        width: 16,
                        height: 16
                    )
                )
            }
            return path
        }
    }
}
