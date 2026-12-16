import Combine

extension SettingsStore {
    var iconPresentationPublisher: AnyPublisher<IconPresentationSettings, Never> {
        // One publication per icon-settings change, carrying both the legacy
        // projection and the V1 configuration derived from the *same* appearance
        // snapshot.
        //
        // The settings pane mutates the individual `@Published` icon settings;
        // the persisted V1 payload (`$iconConfiguration`) is only rewritten by
        // an explicit legacy compatibility update. Deriving the V1 configuration
        // from the appearance here
        // (instead of combining `$iconConfiguration`) is what keeps the menu bar
        // in step with the settings surface.
        Publishers.CombineLatest3(
            Publishers.CombineLatest4(
                iconAppearancePublisher,
                $testsChargingEffect,
                $inputSourceMarkerStyle,
                $bottomIndicatorSource
            ),
            $inputSourceCaseDisplay,
            Publishers.CombineLatest4(
                $bottomIndicatorMetric,
                Publishers.CombineLatest4(
                    $wifiBottomIndicatorStyle,
                    $batteryBottomIndicatorStyle, $metricBottomIndicatorStyle,
                    $bluetoothVolumeColor
                ),
                $iconSlotBindings, $iconConfiguration
            )
        )
        .map { appearanceAndFlags, caseDisplay, metricAndBindings in
            let (appearance, testsChargingEffect, markerStyle, bottomIndicatorSource) = appearanceAndFlags
            let (bottomIndicatorMetric, styles, _, _) = metricAndBindings
            let slotBindings = self.effectiveIconSlotBindings(
                appearance: appearance,
                inputSourceMarkerStyle: markerStyle,
                bottomIndicatorSource: bottomIndicatorSource,
                bottomIndicatorMetric: bottomIndicatorMetric
            )
            // `styles.3` is the publisher's NEW Bluetooth volume colour, so this
            // avoids the `@Published` willSet lag of reading the live store.
            return Self.iconPresentationSettings(
                appearance: appearance,
                testsChargingEffect: testsChargingEffect,
                inputSourceMarkerStyle: markerStyle,
                inputSourceCaseDisplay: caseDisplay,
                bottomIndicatorSource: bottomIndicatorSource,
                bottomIndicatorMetric: bottomIndicatorMetric,
                bottomIndicatorStyle: Self.iconBottomIndicatorStyle(
                    for: bottomIndicatorSource,
                    volume: appearance.volumeOptions.displayStyle,
                    wifi: styles.0,
                    battery: styles.1,
                    metric: styles.2
                ),
                bluetoothVolumeColor: styles.3,
                slotBindings: slotBindings
            )
        }
        .removeDuplicates()
        .eraseToAnyPublisher()
    }

    // MARK: - Shared construction

    /// The dot/arc style one bottom source draws with.
    ///
    /// Shared by the main icon's publisher and the ring instances so a source
    /// selection resolves to the same style on every surface.
    static func iconBottomIndicatorStyle(
        for source: BottomIndicatorSource,
        volume: VolumeDisplayStyle,
        wifi: VolumeDisplayStyle,
        battery: VolumeDisplayStyle,
        metric: VolumeDisplayStyle
    ) -> VolumeDisplayStyle {
        switch source {
        case .volume, .hidden: volume
        case .wifi: wifi
        case .battery: battery
        case .metric: metric
        }
    }

    /// The footer colour role a Bluetooth volume colour selection resolves to.
    static func iconColorRole(
        for selection: BluetoothVolumeColorSelection
    ) -> IconColorRole? {
        switch selection {
        case .automatic: nil
        case let .custom(color): .custom(color)
        }
    }

    /// The runtime-only options missing from the V1 schema, built from one
    /// appearance and the three-layer selections in effect for that surface.
    static func iconRuntimePresentationOptions(
        appearance: StatusIconAppearance,
        bottomIndicatorSource: BottomIndicatorSource,
        bottomIndicatorMetric: BottomIndicatorMetric,
        bottomIndicatorStyle: VolumeDisplayStyle,
        bluetoothVolumeColor: BluetoothVolumeColorSelection
    ) -> IconPresentationRuntimeOptions {
        IconPresentationRuntimeOptions(
            connectionCenterSource: appearance.connectionOptions.centerSource,
            connectionCenterMetric: appearance.connectionOptions.centerMetric,
            connectionCenterCustomIcon: appearance.connectionOptions.centerCustomIcon,
            prioritizesNetworkErrorsOverInputSource: appearance.connectionOptions.prioritizesNetworkErrors,
            batteryFullThreshold: appearance.batteryOptions.fullThreshold,
            bluetoothAudioIconChoice: appearance.bluetoothAudioOptions.iconChoice,
            bottomIndicatorSource: bottomIndicatorSource,
            bottomIndicatorMetric: bottomIndicatorMetric,
            bottomIndicatorStyle: bottomIndicatorStyle,
            bluetoothVolumeColorRole: iconColorRole(for: bluetoothVolumeColor),
            iconShape: appearance.iconShape
        )
    }

    /// One runtime settings snapshot, from an appearance plus the layer
    /// selections derived from it.
    ///
    /// The main icon's publisher and every ring instance call this, so a new
    /// icon setting cannot reach one surface without reaching the other.
    static func iconPresentationSettings(
        appearance: StatusIconAppearance,
        testsChargingEffect: Bool,
        inputSourceMarkerStyle: InputSourceMarkerStyle,
        inputSourceCaseDisplay: InputSourceCaseDisplay,
        bottomIndicatorSource: BottomIndicatorSource,
        bottomIndicatorMetric: BottomIndicatorMetric,
        bottomIndicatorStyle: VolumeDisplayStyle,
        bluetoothVolumeColor: BluetoothVolumeColorSelection,
        slotBindings: IconSlotBindingsV1
    ) -> IconPresentationSettings {
        IconPresentationSettings(
            configuration: IconPresentationConfiguration(
                battery: appearance.batteryOptions,
                connection: appearance.connectionOptions,
                volume: appearance.volumeOptions,
                bluetooth: appearance.bluetoothAudioOptions,
                iconShape: appearance.iconShape
            ),
            menuBarSize: appearance.iconSize,
            testsChargingEffect: testsChargingEffect,
            iconConfiguration: iconConfiguration(
                from: appearance,
                inputSourceMarkerStyle: inputSourceMarkerStyle,
                inputSourceCaseDisplay: inputSourceCaseDisplay
            ),
            runtimeOptions: iconRuntimePresentationOptions(
                appearance: appearance,
                bottomIndicatorSource: bottomIndicatorSource,
                bottomIndicatorMetric: bottomIndicatorMetric,
                bottomIndicatorStyle: bottomIndicatorStyle,
                bluetoothVolumeColor: bluetoothVolumeColor
            ),
            slotBindings: slotBindings,
            hardwareMetricColors: appearance.hardwareMetricColors,
            hardwareDownloadCapMbps: appearance.hardwareDownloadCapMbps,
            hardwareUploadCapMbps: appearance.hardwareUploadCapMbps
        )
    }
}
