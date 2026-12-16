import Foundation

enum IconPresentationMapper {
    static func resolve(
        inputs: IconResolutionInputs,
        configuration: IconConfigurationV1,
        bindings: IconSlotBindingsV1? = nil
    ) -> IconResolutionOutput {
        IconCompositionResolver.resolve(
            inputs: inputs, configuration: configuration, bindings: bindings)
    }

    static func scene(
        inputs: IconPresentationInputs,
        configuration: IconPresentationConfiguration,
        now: Date = Date()
    ) -> IconSceneState {
        // #253: the "charging status inside the ring" middle-icon mode draws the
        // battery/charging status in the centre. The level percentage lives there
        // while on battery, so the top gap closes to keep that number from being
        // drawn twice. While charging / on power the centre shows the bolt or
        // plug instead, so the top gap stays available and keeps the level
        // percentage visible (see `batteryState`).
        let battery = inputs.snapshot.battery
        let chargingStatusCenter = configuration.connection.centerSource == .chargingStatus
            && battery.isPresent
        let closesRing = chargingStatusCenter
            && !battery.isCharging
            && !battery.isConnectedToPower
        return IconSceneState(
            outerRing: batteryState(
                battery,
                isHighPowerMode: inputs.isHighPowerMode,
                options: configuration.battery,
                closesRing: closesRing,
                chargingStatusCenter: chargingStatusCenter,
                shape: configuration.iconShape
            ),
            center: centerState(inputs: inputs, configuration: configuration, now: now),
            footer: footerState(inputs: inputs, configuration: configuration),
            statusColors: configuration.battery.usesStatusColors
                ? configuration.battery.batteryStatusColors : .standard,
            bluetoothIconColor: configuration.bluetooth.iconColor,
            bottomIndicatorSource: inputs.bottomIndicatorSource
        )
    }

    private static func batteryState(
        _ battery: BatteryStatus,
        isHighPowerMode: Bool,
        options: BatteryIconOptions,
        closesRing: Bool,
        chargingStatusCenter: Bool,
        shape: IconRingShape
    ) -> OuterRingState? {
        // A Mac with no battery has no real level, so its ring is a full
        // decorative circle that never shows the placeholder 100%. Its colour
        // still follows the status palette: a battery-less Mac is always on AC
        // power, so the connected colour applies, and Low/High Power Mode keep
        // their precedence. The top gap may carry the chosen decorative bolt or
        // plug marker (see `batteryGapContent`).
        let isPresent = battery.isPresent
        let (role, color) = batteryColorRole(
            battery,
            isHighPowerMode: isHighPowerMode,
            options: options
        )

        // A Mac with no battery always reads as a full, complete ring; a real
        // battery follows `fullThreshold`. Either way the placeholder 100% never
        // becomes a number.
        let progress = isPresent
            ? StatusMappings.batteryProgress(battery, fullThreshold: options.fullThreshold)
            : 1

        let naturalGapContent = StatusMappings.batteryGapContent(battery, options: options)
        // The "inside the ring" mode draws its status in the middle slot. When the
        // centre carries the level percentage (on battery) the top gap closes so
        // the same number is not drawn twice. When the centre carries the bolt or
        // plug instead, the top gap shows the level percentage, so the battery
        // percentage is never lost while charging or connected to power.
        let gapContent: BatteryGapContent
        if closesRing {
            gapContent = naturalGapContent
        } else if chargingStatusCenter {
            // Keep the level percentage in the gap whenever the user wants
            // numerals anywhere (on battery, or for this power state), so the
            // centre can carry the bolt/plug without losing the level.
            let wantsPercentage = options.onBatteryMarker == .percentage
                || (battery.isCharging ? options.chargingMarker : options.connectedMarker) == .percentage
            gapContent = wantsPercentage ? .percentage : .empty
        } else {
            gapContent = naturalGapContent
        }
        let gapStyle: RingGapStyle = switch gapContent {
        case .empty: .closed
        case .percentage: .value
        case .bolt, .plug: .indicator
        }
        // The "inside the ring" mode draws its status in the middle slot, so the
        // top gap closes and its own accessory (percentage/bolt/plug) is not
        // drawn — otherwise the same value would appear twice.
        let gap: RingGapStyle = closesRing ? .closed : gapStyle
        let accessory: RingAccessoryState? = closesRing
            ? nil
            : gapContent.ringAccessory(battery: battery, scale: options.textScale)
        let effect: RingEffectState? = options.showsChargingEffect
                && battery.isPresent
                && battery.isCharging
                && !battery.isCharged
            ? RingEffectState(
                pulsesAccessory: gapContent == .bolt && options.showsChargingBoltHeartbeat,
                tintsAccessory: gapContent == .bolt
                    && options.showsChargingBoltHeartbeat
                    && options.usesStatusColors
                    && role != .foreground
            )
            : nil

        return OuterRingState(
            segments: [
                RingSegmentState(
                    progress: progress,
                    color: color
                )
            ],
            gap: gap,
            accessory: accessory,
            effect: effect,
            strokeScale: options.ringStrokeScale,
            // `.split` only has meaning while a top gap consumes progress, so a
            // closed ring keeps the historical 0–100% arc.
            gapProgressMode: closesRing || !options.splitGapProgress ? .absorbed : .split,
            shape: shape
        )
    }

    private static func centerState(
        inputs: IconPresentationInputs,
        configuration: IconPresentationConfiguration,
        now: Date
    ) -> CenterState? {
        let snapshot = inputs.snapshot
        let battery = snapshot.battery
        let connectionOptions = configuration.connection
        let bluetoothOptions = configuration.bluetooth

        if connectionOptions.prioritizesNetworkErrors,
           StatusMappings.isNetworkOffline(wifi: snapshot.wifi, connection: snapshot.connection) {
            return networkState(snapshot: snapshot, options: connectionOptions)
        }

        // A custom glyph owns the centre until the user picks another source.
        // The icon spec is runtime-only, so a menu-bar icon change does not
        // rewrite the V1 slot binding; an empty spec draws the plus
        // placeholder below.
        if connectionOptions.centerSource == .customIcon {
            if let icon = connectionOptions.centerCustomIcon,
               let center = customCenterState(icon, scale: connectionOptions.wifiScale) {
                return center
            }
            // Custom is selected but no drawable glyph is stored yet: draw a
            // plus in the centre so the slot, its tile preview and the live
            // menu bar all show the same "pick an icon" placeholder.
            return customCenterPlaceholder(scale: connectionOptions.wifiScale)
        }

        // The user asked the centre slot to carry whole-machine watts. Its text
        // follows the "Wi-Fi Icon Size" centre-symbol scale so the number grows
        // and shrinks with the network glyph it replaces. A genuine outage was
        // handled above when the warning toggle is on.
        if connectionOptions.centerSource == .power {
            let textScale = connectionOptions.wifiScale
            if let sample = inputs.systemPower,
               sample.isFresh(at: now),
               sample.watts.isFinite {
                // Integer watts, no unit, laid out for at most three digits.
                // Clamp in Double space so a pathological sample can never trap
                // an Int conversion.
                let watts = Int(min(999, max(0, sample.watts)).rounded())
                return .text(IconTextState(text: "\(watts)", color: .primary, scale: textScale))
            }
            // Never a fake 0 W. A battery Mac may still show its level; a Mac
            // with no battery shows an honest placeholder instead of inventing
            // a percentage it does not have.
            if battery.isPresent {
                return .text(IconTextState(text: "\(battery.percentage)", color: .primary, scale: textScale))
            }
            return .text(IconTextState(text: "--", color: .primary, scale: textScale))
        }

        // The numeric hardware centre is normally drawn by the hardware-monitor
        // plugin, which owns the metric samples. This legacy projection has no
        // hardware snapshot, so it keeps the slot's shape with the same "no
        // reading" placeholder the plugin draws and never substitutes the network
        // glyph for a reading it cannot produce.
        if connectionOptions.centerSource == .hardwareMetric {
            return .text(IconTextState(
                text: "--",
                color: .primary,
                scale: connectionOptions.wifiScale
            ))
        }

        if connectionOptions.centerSource == .chargingStatus {            // The charging status replaces the middle glyph (#253): the level
            // percentage while on battery, the bolt while charging, and the plug
            // whenever the machine is on power (including charged / held). A Mac
            // with no battery has no status to show, so it falls through to the
            // network glyph instead of inventing one.
            let textScale = connectionOptions.wifiScale
            if battery.isPresent {
                if battery.isCharging, !battery.isCharged {
                    return .symbol(IconSymbolState(
                        source: .primitive(.bolt),
                        color: .primary,
                        scale: textScale
                    ))
                }
                if battery.isConnectedToPower {
                    return .symbol(IconSymbolState(
                        source: .primitive(.plug),
                        color: .primary,
                        scale: textScale
                    ))
                }
                return .text(IconTextState(
                    text: "\(battery.percentage)",
                    color: .primary,
                    scale: textScale
                ))
            }
        }

        if connectionOptions.centerSource == .batteryPercentage,
           battery.isPresent {
            // Every numeric centre mode shares the same size rule: the Wi-Fi
            // Icon Size scale, so switching between percentage and watts does
            // not change the number's size. Without a battery the slot falls
            // through to the network glyph instead of inventing a level.
            return .text(IconTextState(
                text: "\(battery.percentage)",
                color: .primary,
                scale: connectionOptions.wifiScale
            ))
        }

        // Unavailable selected content falls back directly to the network.
        if connectionOptions.centerSource == .inputSource,
           let inputSource = inputs.inputSource {
            return inputSourceCenterState(inputSource, scale: connectionOptions.wifiScale)
        }

        if connectionOptions.centerSource == .bluetoothDevice,
           StatusMappings.canShowBluetoothIcon(
            currentDevice: snapshot.volume.currentDevice,
            options: bluetoothOptions
        ) {
            let source: IconSymbolSource
            if let override = bluetoothOptions.networkIconSymbolOverride {
                // The explicitly picked Bluetooth device always wins over the
                // global audio glyph, including when that device is inactive.
                source = .symbol(name: override, variableValue: nil, fallback: "dot.radiowaves.left.and.right")
            } else if snapshot.volume.currentDevice?.isBluetoothAudio == true,
                      let selectedSymbol = bluetoothOptions.iconChoice.symbolName {
                source = .symbol(name: selectedSymbol, variableValue: nil, fallback: "headphones")
            } else if let audioIcon = inputs.audioIcon {
                source = audioIcon
            } else {
                source = .symbol(name: "headphones", variableValue: nil, fallback: nil)
            }
            // Primary draws the label colour directly (and stays template-safe);
            // blue and custom go through the scene-carried Bluetooth icon colour.
            let color: IconColorRole = bluetoothOptions.iconColor == .primary
                ? .primary : .bluetoothIcon
            return .symbol(IconSymbolState(source: source, color: color, scale: bluetoothOptions.symbolScale))
        }

        return networkState(snapshot: snapshot, options: connectionOptions)
    }

    /// Draws a user-picked menu-bar glyph in the centre. Symbols keep the
    /// shared centre-symbol size; characters and emoji use the value-text size
    /// (the same baseline as percentages) and keep the chosen face so the
    /// picker's font controls are honoured.
    private static func customCenterState(_ icon: MenuBarIconSpec, scale: Double) -> CenterState? {
        switch icon.source {
        case let .sfSymbol(name):
            return .symbol(IconSymbolState(
                source: .symbol(
                    name: name,
                    variableValue: nil,
                    fallback: "questionmark.square.dashed"
                ),
                color: .primary,
                scale: scale
            ))
        case let .character(value):
            // The menu-bar picker always writes a bold flag; defaulting it keeps
            // an imported spec on the same regular face the menu bar draws.
            return .text(IconTextState(
                text: String(value.prefix(1)),
                color: .primary,
                scale: scale,
                fontFamily: icon.fontFamily,
                isBold: icon.isBold ?? false
            ))
        case let .emoji(value):
            return .text(IconTextState(text: value, color: .primary, scale: scale))
        case .asset:
            // Assets resolve through the menu bar's image catalog, which the
            // centre renderer cannot load; fall back to the network glyph.
            return nil
        }
    }

    private static func customCenterPlaceholder(scale: Double) -> CenterState {
        .symbol(IconSymbolState(
            source: .symbol(name: "plus", variableValue: nil, fallback: "plus"),
            color: .primary,
            scale: scale
        ))
    }

    private static func networkState(snapshot: StatusSnapshot, options connectionOptions: ConnectionIconOptions) -> CenterState {
        if snapshot.connection == .ethernet {
            if connectionOptions.showsWiFiIconForEthernet {
                return wifiSymbol(variableValue: 1, color: .primary, scale: connectionOptions.wifiScale)
            }
            return .symbol(IconSymbolState(source: .primitive(.wiredPort), color: .primary, scale: 1))
        }

        return wifiState(snapshot.wifi, options: connectionOptions)
    }

    /// The input-source glyph: the source's own icon, then its short label,
    /// then a neutral keyboard symbol. Never returns `nil`, so a selected
    /// source can never blank the centre slot.
    ///
    /// `scale` is the Wi-Fi size the user chose: the input source takes over
    /// the slot the Wi-Fi glyph sits in, so it follows the same control from
    /// the same base — the Wi-Fi symbol's point size and the image's 42-unit
    /// box are calibrated to each other, so both grow together.
    static func inputSourceCenterState(
        _ source: InputSourceDescriptor,
        scale: Double
    ) -> CenterState {
        if let iconURL = source.iconURL {
            return .symbol(IconSymbolState(
                source: .image(url: iconURL, fallbackSymbol: "keyboard"),
                color: .primary,
                scale: scale
            ))
        }
        if let label = source.shortLabel, !label.isEmpty {
            return .text(IconTextState(text: label, color: .primary, scale: scale))
        }
        return .symbol(IconSymbolState(
            source: .symbol(name: "keyboard", variableValue: nil, fallback: nil),
            color: .primary,
            scale: scale
        ))
    }

    private static func wifiState(_ wifi: WiFiStatus, options: ConnectionIconOptions) -> CenterState {
        switch wifi.state {
        case .connected:
            return connectedWiFi(rssi: wifi.rssi, scale: options.wifiScale)
        case .notAssociated:
            return wifiSymbol(variableValue: 0, color: .primary, scale: options.wifiScale)
        case .off, .unavailable:
            return wifiSymbol(name: "wifi.slash", variableValue: 1, color: .primary, scale: options.wifiScale)
        case .noInternet:
            return wifiSymbol(name: "wifi.exclamationmark", variableValue: 1, color: .primary, scale: options.wifiScale)
        case .hotspot where options.showsWiFiIconForHotspot:
            return connectedWiFi(rssi: wifi.rssi, scale: options.wifiScale)
        case .hotspot:
            return wifiSymbol(name: "personalhotspot", variableValue: 1, color: .primary, scale: options.wifiScale)
        case .temporary where options.showsWiFiIconForTemporaryConnection:
            return connectedWiFi(rssi: wifi.rssi, scale: options.wifiScale)
        case .temporary:
            return .symbol(IconSymbolState(source: .primitive(.screenWedge), color: .primary, scale: options.wifiScale))
        case .shared where options.showsWiFiIconForInternetSharing:
            return connectedWiFi(rssi: wifi.rssi, scale: options.wifiScale)
        case .shared:
            return .symbol(IconSymbolState(source: .primitive(.arrowWedge), color: .primary, scale: options.wifiScale))
        }
    }

    private static func connectedWiFi(rssi: Int?, scale: Double) -> CenterState {
        let bars = StatusMappings.wifiBars(rssi: rssi)
        let variableValue: Double = switch bars {
        case 3: 1
        case 2: 0.66
        case 1: 0.33
        default: 0
        }
        // An associated interface must never render as a faded, disabled glyph.
        // A missing reading means "unknown", not "no signal", so it keeps the
        // full foreground tint; only a genuinely weak-but-known reading uses the
        // muted track. Otherwise a transient invalid `rssiValue()` blanks the
        // connected icon (issue #110).
        let color: IconColorRole = (rssi == nil) ? .primary : (bars == 0 ? .inactive : .primary)
        return wifiSymbol(variableValue: variableValue, color: color, scale: scale)
    }

    private static func wifiSymbol(
        name: String = "wifi",
        variableValue: Double,
        color: IconColorRole,
        scale: Double
    ) -> CenterState {
        .symbol(IconSymbolState(
            source: .symbol(name: name, variableValue: variableValue, fallback: nil),
            color: color,
            scale: scale
        ))
    }

    /// Builds the bottom indicator for the selected data source.
    ///
    /// The appearance (four dots or arc) is shared by every source; only the
    /// quantity and its progress differ. `hidden` returns no footer at all.
    private static func footerState(
        inputs: IconPresentationInputs,
        configuration: IconPresentationConfiguration
    ) -> FooterState? {
        let options = configuration.volume
        switch inputs.bottomIndicatorSource {
        case .hidden:
            return nil
        case .volume:
            return volumeFooter(
                inputs.snapshot.volume,
                options: options,
                bluetoothOptions: configuration.bluetooth
            )
        case .wifi:
            guard let bars = wifiFooterBars(inputs.snapshot.wifi) else { return nil }
            return progressFooter(
                dotSteps: wifiDotSteps(bars: bars),
                arcProgress: Double(bars) / 3.0,
                color: .primary,
                options: options
            )
        case .battery:
            let battery = inputs.snapshot.battery
            guard battery.isPresent else { return nil }
            let progress = Double(battery.percentage) / 100.0
            // The bottom battery reuses the top ring's status colour and the
            // same settings field (`usesStatusColors` / `batteryStatusColors`),
            // so both surfaces always agree on the battery's colour.
            let (_, color) = batteryColorRole(
                battery,
                isHighPowerMode: inputs.isHighPowerMode,
                options: configuration.battery
            )
            return progressFooter(
                dotSteps: StatusMappings.volumeSteps(scalar: progress, isMuted: false) ?? 0,
                arcProgress: progress,
                color: color,
                options: options
            )
        case .metric:
            // The live path renders this through the hardware-monitor footer
            // plugin; this branch keeps the legacy mapper (previews, guide art)
            // consistent when it is handed real hardware samples.
            return HardwareRingMapper.footerState(
                metric: inputs.bottomIndicatorMetric,
                snapshot: inputs.sources.hardwareMetrics,
                configuration: .default,
                levels: inputs.sources.hardwareRingLevels,
                metricColors: inputs.sources.hardwareMetricColors,
                speedCapsMbps: inputs.sources.hardwareSpeedCapsMbps,
                now: .now,
                style: options.displayStyle,
                strokeScale: options.ringStrokeScale
            )
        }
    }

    /// Resolves the top ring's battery status role and its icon colour. The
    /// bottom battery footer calls this too, so both always draw the same status
    /// colour from the same settings.
    static func batteryColorRole(
        _ battery: BatteryStatus,
        isHighPowerMode: Bool,
        options: BatteryIconOptions
    ) -> (role: BatteryColorRole, color: IconColorRole) {
        // nil means automatic: a battery-less Mac defaults to black/white, a Mac
        // with a battery defaults to the connected colour.
        let monochromeCharging = options.monochromeCharging ?? !battery.isPresent
        let role: BatteryColorRole = options.usesStatusColors
            ? StatusMappings.batteryColorRole(
                battery,
                criticalThreshold: options.criticalThreshold,
                isHighPowerMode: isHighPowerMode,
                treatAsConnected: !battery.isPresent,
                monochromeCharging: monochromeCharging
            )
            : .foreground
        let color: IconColorRole = switch role {
        case .discharging: .discharging
        case .foreground: .primary
        case .critical: .critical
        case .lowPower: .lowPower
        case .highPower: .highPower
        case .charging: .powered
        case .connected: .connected
        }
        return (role, color)
    }

    private static func volumeFooter(
        _ volume: VolumeStatus,
        options: VolumeIconOptions,
        bluetoothOptions: BluetoothAudioIconOptions
    ) -> FooterState {
        let finiteScalar = volume.scalar.flatMap { $0.isFinite ? $0 : nil }
        // The custom Bluetooth audio colour applies only while a Bluetooth output
        // is current. `nil` role keeps the normal primary colour.
        let bluetoothColor: IconColorRole? = volume.currentDevice?.isBluetoothAudio == true
            ? (bluetoothOptions.volumeColorRole
                ?? (bluetoothOptions.usesVolumeColor ? .bluetooth : nil))
            : nil

        switch options.displayStyle {
        case .dots:
            let steps = StatusMappings.volumeSteps(scalar: finiteScalar, isMuted: volume.isMuted) ?? 0
            let color: IconColorRole = (bluetoothColor != nil && steps > 0)
                ? bluetoothColor! : .primary
            return .dots(DotsState(count: 4, activeCount: steps, color: color,
                                   strokeScale: options.ringStrokeScale))
        case .arc:
            let effectiveProgress = volume.isMuted ? 0 : (finiteScalar ?? 0)
            let color: IconColorRole = (bluetoothColor != nil && effectiveProgress > 0)
                ? bluetoothColor! : .primary
            return .arc(ArcState(progress: effectiveProgress, color: color,
                                 strokeScale: options.ringStrokeScale))
        }
    }

    /// Wi-Fi bar count (0...3) for the bottom indicator, reusing the icon's
    /// existing signal-level mapping.
    ///
    /// Returns `nil` when there is no usable reading — off, not associated,
    /// unavailable, or an associated interface whose RSSI is missing or
    /// invalid. `nil` hides the footer instead of drawing a misleading empty
    /// ("no signal") bar; a valid but very weak reading still returns 0 and is
    /// drawn as no active dots.
    private static func wifiFooterBars(_ wifi: WiFiStatus) -> Int? {
        switch wifi.state {
        case .connected, .noInternet, .hotspot, .temporary, .shared:
            guard let rssi = wifi.rssi, rssi < 0 else { return nil }
            return StatusMappings.wifiBars(rssi: rssi)
        case .notAssociated, .off, .unavailable:
            return nil
        }
    }

    /// Maps the icon's 3-bar Wi-Fi scale onto the four-dot footer so a full
    /// (3-bar) reading fills all four dots instead of leaving one permanently
    /// empty. The arc keeps the natural 0–3 progress; only the discrete dots
    /// need the 3→4 spread.
    private static func wifiDotSteps(bars: Int) -> Int {
        let clamped = min(3, max(0, bars))
        return Int((Double(clamped) / 3.0 * 4.0).rounded())
    }

    /// Shared dot/arc construction for the Wi-Fi and battery sources, which
    /// have no per-device colour of their own.
    private static func progressFooter(
        dotSteps: Int,
        arcProgress: Double,
        color: IconColorRole,
        options: VolumeIconOptions
    ) -> FooterState {
        switch options.displayStyle {
        case .dots:
            return .dots(DotsState(count: 4, activeCount: dotSteps, color: color,
                                   strokeScale: options.ringStrokeScale))
        case .arc:
            return .arc(ArcState(progress: arcProgress, color: color,
                                 strokeScale: options.ringStrokeScale))
        }
    }
}
