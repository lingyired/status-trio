struct LegacyIconPlugin: IconContentPlugin {
    let descriptor = IconContentPluginDescriptor(id: "builtin.legacy", presentations: [
        .init(id: "ring", slot: .outerRing, title: .iconDesignerSourceLegacy, isSelectable: false),
        .init(id: "center", slot: .center, title: .iconDesignerSourceLegacy, isSelectable: false),
        .init(id: "charging-status", slot: .center, title: .iconDesignerSourceLegacy, isSelectable: false),
        .init(id: "power", slot: .center, title: .iconDesignerSourceLegacy, isSelectable: false)
    ])

    func resolve(presentationID: String, context: IconContentContext) -> SourceResult<IconContentPayload> {
        // Resolve at the scene's instant, not the wall clock: freshness checks
        // (system watts, hardware samples) must follow the `now` the caller
        // passed so a deterministic scene stays deterministic.
        let scene = IconPresentationMapper.scene(
            inputs: context.inputs.system,
            configuration: context.legacy,
            now: context.now
        )
        switch presentationID {
        case "ring": return .available(.outerRing(scene.outerRing))
        case "center", "charging-status", "power":
            return .available(.center(scene.center))
        default: return .unavailable(.unavailable)
        }
    }

    func dependencies(presentationID: String, context: IconContentDependencyContext) -> IconContentDependencies {
        return .init()
    }

    func capabilities(presentationID: String, context: IconContentDependencyContext) -> Set<IconDesignerBehaviorCapability> {
        return presentationID == "ring" ? [.systemBattery] : [.legacyBatteryPercentageInCenter, .networkRepresentation, .bluetoothOutputAppearance]
    }

}
