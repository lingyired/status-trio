import Foundation
import Darwin

/// The chip generation a temperature plan belongs to. Unknown generations never
/// inherit a neighbouring generation's keys: a wrong key can read a plausible
/// number for a different physical sensor, which is worse than no reading.
enum SensorChipFamily: String, Equatable, Sendable {
    case intel
    case m1
    case m2
    case m3
    case m4
    case m5
    case m6
    case a18Pro
    case unknown
}

enum SensorChipVariant: String, Equatable, Sendable {
    case base
    case pro
    case max
    case ultra
    case unknown
}

/// Everything the catalog uses to select a plan. `modelIdentifier` is kept even
/// where the brand string is enough, because some SKUs share a brand name and
/// only the model identifier (or a real-device dump) separates their key layout.
struct MachineIdentity: Equatable, Sendable {
    let chipName: String?
    let chipFamily: SensorChipFamily
    let chipVariant: SensorChipVariant
    let modelIdentifier: String?
    let architecture: String

    init(chipName: String?, modelIdentifier: String? = nil, architecture: String = MachineIdentity.currentArchitecture) {
        self.chipName = chipName
        self.modelIdentifier = modelIdentifier
        self.architecture = architecture
        let parsed = Self.parse(chipName: chipName)
        chipFamily = parsed.family
        chipVariant = parsed.variant
    }

    init(platform: SensorPlatform, modelIdentifier: String? = nil) {
        switch platform {
        case .intel:
            self.init(chipName: "Intel", modelIdentifier: modelIdentifier, architecture: "x86_64")
        case .appleSilicon(let name):
            self.init(chipName: name, modelIdentifier: modelIdentifier)
        case .unknown:
            self.init(chipName: nil, modelIdentifier: modelIdentifier)
        }
    }

    static func current() -> MachineIdentity {
        let platform = SensorPlatform.current()
        let model = currentModelIdentifier()
        switch platform {
        case .appleSilicon(let name):
            return MachineIdentity(chipName: name, modelIdentifier: model)
        case .intel:
            return MachineIdentity(chipName: "Intel", modelIdentifier: model, architecture: "x86_64")
        case .unknown:
            return MachineIdentity(chipName: nil, modelIdentifier: model)
        }
    }

    var isAppleSilicon: Bool {
        chipFamily != .intel && chipFamily != .unknown
    }

    /// `hw.model` is stable for the lifetime of a boot; reading it once per
    /// reader construction is enough and keeps the sampling path free of sysctl.
    static func currentModelIdentifier() -> String? {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0, size < 128 else {
            return nil
        }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &bytes, &size, nil, 0) == 0,
              let terminator = bytes.firstIndex(of: 0), terminator > 0 else { return nil }
        return String(decoding: bytes[..<terminator].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    static var currentArchitecture: String {
        #if arch(x86_64)
        return "x86_64"
        #elseif arch(arm64)
        return "arm64"
        #else
        return "unknown"
        #endif
    }

    private static func parse(chipName: String?) -> (family: SensorChipFamily, variant: SensorChipVariant) {
        guard let chipName, !chipName.isEmpty else { return (.unknown, .unknown) }
        if chipName == "Intel" || chipName.localizedCaseInsensitiveContains("Intel") {
            return (.intel, .unknown)
        }
        // A18 Pro is the only A-series part currently relevant to macOS
        // diagnostics. Do not map A17/A19 into its sensor layout.
        if chipName == "Apple A18 Pro" {
            return (.a18Pro, .pro)
        }
        guard chipName.hasPrefix("Apple M") else { return (.unknown, .unknown) }
        let parts = chipName.split(separator: " ")
        guard parts.count >= 2, parts[1].hasPrefix("M"),
              let generation = Int(parts[1].dropFirst()), (1...6).contains(generation) else {
            return (.unknown, .unknown)
        }
        let family: SensorChipFamily
        switch generation {
        case 1: family = .m1
        case 2: family = .m2
        case 3: family = .m3
        case 4: family = .m4
        case 5: family = .m5
        default: family = .m6
        }
        let variant: SensorChipVariant
        if parts.count >= 3 {
            switch parts[2] {
            case "Pro": variant = .pro
            case "Max": variant = .max
            case "Ultra": variant = .ultra
            default: variant = .unknown
            }
        } else {
            variant = .base
        }
        return (family, variant)
    }
}

/// The physical quantity a key measures. This is deliberately narrower than a
/// generic SMC catalog: only keys used by the shipping sampling path are here.
enum SensorMetric: String, Equatable, Sendable {
    case cpuCore
    case cpuCluster
    case cpuPerformanceCluster
    case cpuEfficiencyCluster
    case gpuCore
    case gpuCluster
    case batteryTemperature
    case fan
    case backlightPower
    case systemPower
    case inputPower
    case batteryPower
}

/// How a key participates in aggregation.
enum SensorAggregationRole: String, Equatable, Sendable {
    /// Used as the primary representative for its group.
    case preferred
    /// Read only when the preferred key in the same group is unavailable.
    case secondary
    /// A cluster/die aggregate, not a single core.
    case derived
    /// Kept for diagnostics but never averaged into a user-facing value.
    case excluded
}

/// Evidence level. `measured` means a real device produced a plausible value
/// under a load or idle/load comparison; `communityMapped` means multiple
/// independent projects agree on the key; `candidate` means the key exists in a
/// static table but its physical meaning has not been verified here.
enum SensorEvidence: String, Equatable, Sendable {
    case measured
    case communityMapped
    case candidate
    case unsupported
}

/// One key and its semantics. `expectedTypes` are the SMC data types known to
/// carry this quantity (`flt `, `sp78`, `fpe2`, `ui16`, ...). A key is never
/// decoded as a temperature just because it returned bytes.
struct SensorDefinition: Equatable, Sendable {
    let key: String
    let metric: SensorMetric
    let clusterID: String
    let probeID: String
    let role: SensorAggregationRole
    let evidence: SensorEvidence
    let expectedTypes: Set<UInt32>
    let validRange: ClosedRange<Double>
    /// Short provenance note, kept next to the data so future edits do not
    /// silently drop the reason a key was chosen.
    let reference: String

    init(key: String, metric: SensorMetric, clusterID: String, probeID: String,
         role: SensorAggregationRole = .preferred, evidence: SensorEvidence,
         expectedTypes: Set<UInt32> = SensorDefinition.temperatureTypes,
         validRange: ClosedRange<Double> = 0.01...150,
         reference: String) {
        self.key = key
        self.metric = metric
        self.clusterID = clusterID
        self.probeID = probeID
        self.role = role
        self.evidence = evidence
        self.expectedTypes = expectedTypes
        self.validRange = validRange
        self.reference = reference
    }

    /// `flt ` (0x666C7420), `sp78` (0x73703738), `fpe2` (0x66706532),
    /// `ui16` (0x75693136). The decoder still rejects an unknown type; this set
    /// documents the accepted shapes rather than bypassing the check.
    static let temperatureTypes: Set<UInt32> = [0x666C7420, 0x73703738, 0x66706532, 0x75693136]
}

/// A group of probes that describe one physical location. Averaging happens
/// inside the group first, then across groups, so two probes for one core do not
/// count as two cores in the CPU/GPU average.
struct SensorTemperatureGroup: Equatable, Sendable {
    let id: String
    let metric: SensorMetric
    let definitions: [SensorDefinition]
    let aggregation: Aggregation
    let evidence: SensorEvidence

    enum Aggregation: String, Equatable, Sendable {
        case mean
        case maximum
        case firstReadable
    }

    init(id: String, metric: SensorMetric, definitions: [SensorDefinition],
         aggregation: Aggregation = .mean, evidence: SensorEvidence) {
        self.id = id
        self.metric = metric
        self.definitions = definitions
        self.aggregation = aggregation
        self.evidence = evidence
    }

    var keys: [String] { definitions.map(\.key) }

    func representative(from values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        switch aggregation {
        case .mean:
            return values.reduce(0, +) / Double(values.count)
        case .maximum:
            return values.max()
        case .firstReadable:
            return values.first
        }
    }
}

/// The ordered plan for one metric. `fallback` is consulted only when no group
/// in `groups` produced a value; a working primary path never pays for it.
struct SensorTemperaturePlan: Equatable, Sendable {
    let metric: SensorMetric
    let groups: [SensorTemperatureGroup]
    let fallbackGroups: [SensorTemperatureGroup]
    let evidence: SensorEvidence
    let notes: String

    init(metric: SensorMetric, groups: [SensorTemperatureGroup],
         fallbackGroups: [SensorTemperatureGroup] = [],
         evidence: SensorEvidence, notes: String) {
        self.metric = metric
        self.groups = groups
        self.fallbackGroups = fallbackGroups
        self.evidence = evidence
        self.notes = notes
    }

    var keys: [String] { groups.flatMap(\.keys) }
    var allKeys: [String] { keys + fallbackGroups.flatMap(\.keys) }
}

/// Per-machine temperature plans. The catalog is pure data; probing and caching
/// live in `SensorCapabilityCache` and `SensorSMCReader`.
struct SensorCapabilityCatalog: Equatable, Sendable {
    let identity: MachineIdentity
    let cpuPlan: SensorTemperaturePlan
    let gpuPlan: SensorTemperaturePlan
    let batteryTemperatureKeys: [String]

    static func catalog(for identity: MachineIdentity) -> SensorCapabilityCatalog {
        switch identity.chipFamily {
        case .intel:
            return intel(identity)
        case .m1:
            return m1(identity)
        case .m2:
            return m2(identity)
        case .m3:
            return identity.chipVariant == .base ? m3Base(identity) : m3ProMax(identity)
        case .m4:
            return m4(identity)
        case .m5:
            return m5(identity)
        case .m6:
            return m6(identity)
        case .a18Pro:
            return a18Pro(identity)
        case .unknown:
            return unknown(identity)
        }
    }

    // MARK: - Builders

    private static func group(_ id: String, _ metric: SensorMetric, keys: [String],
                              evidence: SensorEvidence, reference: String,
                              aggregation: SensorTemperatureGroup.Aggregation = .mean,
                              expectedTypes: Set<UInt32> = SensorDefinition.temperatureTypes,
                              validRange: ClosedRange<Double> = 0.01...150) -> SensorTemperatureGroup {
        let definitions = keys.enumerated().map { index, key in
            SensorDefinition(key: key, metric: metric, clusterID: id,
                             probeID: "\(id)-\(index)", evidence: evidence,
                             expectedTypes: expectedTypes, validRange: validRange,
                             reference: reference)
        }
        return SensorTemperatureGroup(id: id, metric: metric, definitions: definitions,
                                      aggregation: aggregation, evidence: evidence)
    }

    /// One key per core/cluster: the pre-existing behaviour for generations
    /// whose mapping was already in production.
    private static func singleKeyGroups(_ metric: SensorMetric, keys: [String],
                                        evidence: SensorEvidence, reference: String) -> [SensorTemperatureGroup] {
        keys.enumerated().map { index, key in
            group("\(metric.rawValue)-\(index)", metric, keys: [key], evidence: evidence, reference: reference)
        }
    }

    private static func plan(_ metric: SensorMetric, _ groups: [SensorTemperatureGroup],
                             fallback: [SensorTemperatureGroup] = [],
                             evidence: SensorEvidence, notes: String) -> SensorTemperaturePlan {
        SensorTemperaturePlan(metric: metric, groups: groups, fallbackGroups: fallback,
                              evidence: evidence, notes: notes)
    }

    // MARK: - Intel

    private static func intel(_ identity: MachineIdentity) -> SensorCapabilityCatalog {
        let hex = (0...15).map { String($0, radix: 16, uppercase: true) }
        let cpuKeys = hex.map { "TC\($0)C" } + hex.map { "TC\($0)c" }
        let cpu = plan(.cpuCore,
                       singleKeyGroups(.cpuCore, keys: cpuKeys,
                                       evidence: .communityMapped,
                                       reference: "Stats TC%C/TC%c Intel core-die keys"),
                       fallback: [group("intel-package-fallback", .cpuCluster,
                                        keys: ["TCAD", "TC0D", "TC0E", "TC0F"],
                                        evidence: .candidate,
                                        reference: "Intel package/diode fallback; first readable only",
                                        aggregation: .firstReadable)],
                       evidence: .communityMapped,
                       notes: "Intel keeps the existing core-die mapping; package/diode is used only when no core key answers.")
        let gpu = plan(.gpuCore,
                       singleKeyGroups(.gpuCore, keys: ["TCGC", "TG0D", "TGDD"],
                                       evidence: .communityMapped,
                                       reference: "Stats Intel iGPU / discrete GPU diode"),
                       evidence: .communityMapped,
                       notes: "Intel GPU types differ; the three community keys are probed independently.")
        return SensorCapabilityCatalog(identity: identity, cpuPlan: cpu, gpuPlan: gpu,
                                       batteryTemperatureKeys: ["TB0T", "TB1T", "TB2T"])
    }

    // MARK: - M1

    private static func m1(_ identity: MachineIdentity) -> SensorCapabilityCatalog {
        let cpuKeys = ["Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b"]
        let gpuKeys = ["Tg05", "Tg0D", "Tg0L", "Tg0T"]
        return SensorCapabilityCatalog(
            identity: identity,
            cpuPlan: plan(.cpuCore,
                          singleKeyGroups(.cpuCore, keys: cpuKeys, evidence: .communityMapped,
                                          reference: "Stats M1 CPU core table; M1 base HID fallback verified"),
                          evidence: .communityMapped,
                          notes: "Base M1 keeps the HID fallback. M1 Pro/Max/Ultra use the same SMC keys."),
            gpuPlan: plan(.gpuCore,
                          singleKeyGroups(.gpuCore, keys: gpuKeys, evidence: .communityMapped,
                                          reference: "Stats M1 GPU cluster table"),
                          evidence: .communityMapped,
                          notes: "Four GPU cluster probes; no M1 Ultra die-2 keys are included."),
            batteryTemperatureKeys: ["TB0T", "TB1T", "TB2T"]
        )
    }

    // MARK: - M2

    private static func m2(_ identity: MachineIdentity) -> SensorCapabilityCatalog {
        // iSMC: the four E cores share one aggregate triplet (Te04–06); P cores
        // 1–4 are Tp00–0E and Pro/Max add P5–8 at Tp0W–0k. The second P bank
        // (Tp1A…, "CPU Performance Probe Group") has no reliable core mapping
        // (iSMC #41), so it is deliberately not averaged.
        let efficiency = [["Te04", "Te05", "Te06"]]
        let sharedPerformance = [
            ["Tp00", "Tp01", "Tp02"], ["Tp04", "Tp05", "Tp06"],
            ["Tp08", "Tp09", "Tp0A"], ["Tp0C", "Tp0D", "Tp0E"]
        ]
        let proPerformance = [
            ["Tp0W", "Tp0X", "Tp0Y"], ["Tp0a", "Tp0b", "Tp0c"],
            ["Tp0e", "Tp0f", "Tp0g"], ["Tp0i", "Tp0j", "Tp0k"]
        ]
        let performance = identity.chipVariant == .base
            ? sharedPerformance : sharedPerformance + proPerformance
        let cpuGroups = (efficiency + performance).enumerated().map { index, keys in
            group("m2-\(index)", .cpuCore, keys: keys, evidence: .candidate,
                  reference: "iSMC M2 triplet; E is a cluster aggregate, P bank 2 intentionally omitted",
                  aggregation: .maximum)
        }
        let baseGPU = [["Tg0e", "Tg0f"], ["Tg0m", "Tg0n"], ["Tg0q", "Tg0r"]]
        let proGPU = [["Tg0e", "Tg0f"], ["Tg0W", "Tg0X"], ["Tg0i", "Tg0j"],
                      ["Tg1g", "Tg1h"], ["Tg1k", "Tg1l"]]
        let maxGPU = [["Tg2W", "Tg2X"], ["Tg2e", "Tg2f"], ["Tg3Y", "Tg3Z"]]
        let gpuPairs = identity.chipVariant == .base
            ? baseGPU
            : (identity.chipVariant == .max || identity.chipVariant == .ultra)
                ? proGPU + maxGPU : proGPU
        let gpuGroups = gpuPairs.enumerated().map { index, keys in
            group("m2-gpu-\(index)", .gpuCluster, keys: keys, evidence: .candidate,
                  reference: "iSMC M2 GPU pair (probe+max); max per pair",
                  aggregation: .maximum)
        }
        return SensorCapabilityCatalog(
            identity: identity,
            cpuPlan: plan(.cpuCore, cpuGroups, evidence: .candidate,
                          notes: "iSMC M2 layout: E aggregate + P1–4 (base) or P1–8 (Pro/Max). Base's extra CPU Core Groups and the second P bank are not averaged; Ultra die-2 is not included."),
            gpuPlan: plan(.gpuCluster, gpuGroups, evidence: .candidate,
                          notes: "iSMC M2 GPU pairs per SKU; missing pairs are skipped by the capability cache."),
            batteryTemperatureKeys: ["TB0T", "TB1T", "TB2T"]
        )
    }

    // MARK: - M3

    private static func m3Base(_ identity: MachineIdentity) -> SensorCapabilityCatalog {
        // The M3 Air (Mac15,12) exposes Te05 but none of the Tf14/Tf18/... GPU
        // keys. The twelve Tg* keys below are the owner's verified-readable set,
        // grouped as six probe pairs so the average is six GPU zones, not twelve.
        let gpuPairs: [(String, [String])] = [
            ("gpu-0O-0P", ["Tg0O", "Tg0P"]),
            ("gpu-0C-0D", ["Tg0C", "Tg0D"]),
            ("gpu-0W-0X", ["Tg0W", "Tg0X"]),
            ("gpu-0a-0b", ["Tg0a", "Tg0b"]),
            ("gpu-0i-0j", ["Tg0i", "Tg0j"]),
            ("gpu-0u-0v", ["Tg0u", "Tg0v"])
        ]
        let gpuGroups = gpuPairs.map { id, keys in
            group(id, .gpuCluster, keys: keys, evidence: .communityMapped,
                  reference: "Mac15,12 M3 Air owner dump: all 12 Tg* readable, second probe +4.40 °C; pair = probe+max, take the max",
                  aggregation: .maximum)
        }
        // iSMC's M3 Base layout: 16 P-core triplets for the four P cores, and
        // two E clusters (Te04/05/06, Te0K/0L/0M). Stats' Tf* CPU table is a
        // fabric block and most of it is absent on Mac15,12.
        let performanceTriplets = [
            ["Tp00", "Tp01", "Tp02"], ["Tp04", "Tp05", "Tp06"],
            ["Tp08", "Tp09", "Tp0A"], ["Tp0C", "Tp0D", "Tp0E"],
            ["Tp0G", "Tp0H", "Tp0I"], ["Tp0K", "Tp0L", "Tp0M"],
            ["Tp0O", "Tp0P", "Tp0Q"], ["Tp0S", "Tp0T", "Tp0U"],
            ["Tp0W", "Tp0X", "Tp0Y"], ["Tp0a", "Tp0b", "Tp0c"],
            ["Tp0e", "Tp0f", "Tp0g"], ["Tp0i", "Tp0j", "Tp0k"],
            ["Tp0m", "Tp0n", "Tp0o"], ["Tp0q", "Tp0r", "Tp0s"],
            ["Tp0u", "Tp0v", "Tp0w"], ["Tp0y", "Tp0z", "Tp10"]
        ]
        let efficiencyTriplets = [["Te04", "Te05", "Te06"], ["Te0K", "Te0L", "Te0M"]]
        let cpuGroups = (efficiencyTriplets + performanceTriplets).enumerated().map { index, keys in
            group("m3-base-\(index)", .cpuCore, keys: keys, evidence: .candidate,
                  reference: "iSMC M3 Base (Mac15,13 dump): E triplets + 16 P triplets; target SKU not loaded-tested here",
                  aggregation: .maximum)
        }
        return SensorCapabilityCatalog(
            identity: identity,
            cpuPlan: plan(.cpuCore, cpuGroups, evidence: .candidate,
                          notes: "iSMC M3 Base layout; every group is a probe A/B/max triplet and contributes its maximum. Tf* fabric keys are not CPU and are not probed. Still needs a Mac15,12/13 load dump before claiming verified."),
            gpuPlan: plan(.gpuCluster, gpuGroups, evidence: .communityMapped,
                          notes: "Six Tg* probe pairs from the M3 Air dump; each pair is one GPU zone and contributes its max. Tf14/Tf18/Tf19/Tf1A/Tf24/Tf28/Tf29/Tf2A are KEY_INFO_FAILED on this SKU and are not probed."),
            batteryTemperatureKeys: ["TB0T", "TB1T", "TB2T"]
        )
    }

    private static func m3ProMax(_ identity: MachineIdentity) -> SensorCapabilityCatalog {
        // iSMC (Mac15,9/Mac15,6 dumps) maps the P cores to twelve Tp* triplets.
        // Stats labels twelve Tf* fabric blocks as CPU cores instead; on this
        // Mac15,9, loading the P cores with `yes` lifts Tf04…Tf4E by ~6–8 °C but
        // the Tp* triplets by ~12–18 °C, so the old table understated the die.
        let performanceTriplets = [
            ["Tp04", "Tp05", "Tp06"], ["Tp0C", "Tp0D", "Tp0E"],
            ["Tp0K", "Tp0L", "Tp0M"], ["Tp0R", "Tp0S", "Tp0T"],
            ["Tp0U", "Tp0V", "Tp0W"], ["Tp0a", "Tp0b", "Tp0c"],
            ["Tp0g", "Tp0h", "Tp0i"], ["Tp0m", "Tp0n", "Tp0o"],
            ["Tp16", "Tp17", "Tp18"], ["Tp1E", "Tp1F", "Tp1G"],
            ["Tp1I", "Tp1J", "Tp1K"], ["Tp1Q", "Tp1R", "Tp1S"]
        ]
        // M3 Pro keeps six E cores in three triplets; Max/Ultra keep four in two.
        let efficiencyTriplets = identity.chipVariant == .pro
            ? [["Te04", "Te05", "Te06"], ["Te0G", "Te0H", "Te0I"],
               ["Te0R", "Te0S", "Te0T"]]
            : [["Te04", "Te05", "Te06"], ["Te0K", "Te0L", "Te0M"]]
        let cpuGroups = (efficiencyTriplets + performanceTriplets).enumerated().map { index, keys in
            group("m3-pm-\(index)", .cpuCore, keys: keys, evidence: .communityMapped,
                  reference: "iSMC M3 Pro/Max triplet (probe A/B/max); Mac15,9 idle+load measurement",
                  aggregation: .maximum)
        }
        // iSMC's M3 GPU clusters are Tg* pairs; Tf1*/Tf2* are Fabric blocks that
        // also react to CPU load. Mac15,9 validated the Tg pairs as readable.
        let gpuPairs: [(String, [String])] = [
            ("gpu-04-05", ["Tg04", "Tg05"]), ("gpu-0C-0D", ["Tg0C", "Tg0D"]),
            ("gpu-0K-0L", ["Tg0K", "Tg0L"]), ("gpu-00-01", ["Tg00", "Tg01"]),
            ("gpu-0U-0V", ["Tg0U", "Tg0V"]), ("gpu-0u-0v", ["Tg0u", "Tg0v"]),
            ("gpu-12-13", ["Tg12", "Tg13"]), ("gpu-1A-1B", ["Tg1A", "Tg1B"]),
            ("gpu-1k-1l", ["Tg1k", "Tg1l"]), ("gpu-0y-0z", ["Tg0y", "Tg0z"]),
            ("gpu-1E-1F", ["Tg1E", "Tg1F"]), ("gpu-16-17", ["Tg16", "Tg17"]),
            ("gpu-1s-1t", ["Tg1s", "Tg1t"]), ("gpu-1x-1y", ["Tg1x", "Tg1y"]),
            ("gpu-21-22", ["Tg21", "Tg22"]), ("gpu-29-2A", ["Tg29", "Tg2A"]),
            ("gpu-2H-2I", ["Tg2H", "Tg2I"]), ("gpu-33-34", ["Tg33", "Tg34"]),
            ("gpu-3B-3C", ["Tg3B", "Tg3C"]), ("gpu-3J-3K", ["Tg3J", "Tg3K"]),
            ("gpu-3x-3y", ["Tg3x", "Tg3y"])
        ]
        let gpuGroups = gpuPairs.map { id, keys in
            group(id, .gpuCluster, keys: keys, evidence: .communityMapped,
                  reference: "iSMC M3 GPU pair (same GPU number = probe+max); max per pair",
                  aggregation: .maximum)
        }
        return SensorCapabilityCatalog(
            identity: identity,
            cpuPlan: plan(.cpuCore, cpuGroups, evidence: .communityMapped,
                          notes: "Independent from M3 base. CPU uses the iSMC E-core groups and twelve P-core triplets; Tf* is a fabric block, not a CPU core, and stays out of the average."),
            gpuPlan: plan(.gpuCluster, gpuGroups, evidence: .communityMapped,
                          notes: "iSMC M3 Pro/Max GPU clusters. Tf1*/Tf2* are Fabric, not GPU, and are no longer probed; missing Tg* pairs on smaller SKUs are skipped by the capability cache."),
            batteryTemperatureKeys: ["TB0T", "TB1T", "TB2T"]
        )
    }

    // MARK: - M4

    private static func m4(_ identity: MachineIdentity) -> SensorCapabilityCatalog {
        switch identity.chipVariant {
        case .pro:
            return m4Pro(identity)
        case .base:
            return m4Base(identity)
        case .max, .ultra:
            return m4Max(identity)
        default:
            break
        }
        // Unknown M4 variant: keep the pre-catalog production set rather than
        // guessing which bank or SKU layout applies.
        let cpuKeys = ["Te05", "Te0S", "Te09", "Te0H",
                       "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"]
        let gpuKeys = ["Tg0G", "Tg0H", "Tg0J", "Tg0K", "Tg0L", "Tg0T",
                       "Tg0d", "Tg0e", "Tg0j", "Tg0k", "Tg1U", "Tg1k"]
        return SensorCapabilityCatalog(
            identity: identity,
            cpuPlan: plan(.cpuCore,
                          singleKeyGroups(.cpuCore, keys: cpuKeys, evidence: .candidate,
                                          reference: "Existing M4 table; not re-verified on every SKU"),
                          evidence: .candidate,
                          notes: "Unknown M4 variant; the existing production set is kept."),
            gpuPlan: plan(.gpuCore,
                          singleKeyGroups(.gpuCore, keys: gpuKeys, evidence: .candidate,
                                          reference: "Existing M4 GPU table"),
                          evidence: .candidate,
                          notes: "Unknown M4 variant; existing production GPU set."),
            batteryTemperatureKeys: ["TB0T", "TB1T", "TB2T"]
        )
    }

    /// M4 Pro (Mac16,8) from iSMC report-m4-pro-4 + issue #28: the P cores are
    /// exposed through two alternating banks (Tp00–0c and Tp1i–2G). Only one
    /// bank is live at a time; the parked bank reads exactly 40.0. Merge both
    /// banks into one group per core so the group can drop the parked 40.0.
    private static func m4Pro(_ identity: MachineIdentity) -> SensorCapabilityCatalog {
        let efficiencyTriplets = [["Te04", "Te05", "Te06"], ["Te0R", "Te0S", "Te0T"]]
        let performancePairs: [(String, [String])] = [
            ("p-1", ["Tp00", "Tp01", "Tp02", "Tp1i", "Tp1j", "Tp1k"]),
            ("p-2", ["Tp04", "Tp05", "Tp06", "Tp1m", "Tp1n", "Tp1o"]),
            ("p-3", ["Tp08", "Tp09", "Tp0A", "Tp1q", "Tp1t", "Tp1u"]),
            ("p-4", ["Tp0C", "Tp0D", "Tp0E", "Tp1v", "Tp1w", "Tp1x"]),
            ("p-5", ["Tp0G", "Tp0H", "Tp0I", "Tp1y", "Tp1z", "Tp20"]),
            ("p-6", ["Tp0K", "Tp0L", "Tp0M", "Tp21", "Tp22", "Tp23"]),
            ("p-7", ["Tp0O", "Tp0P", "Tp0Q", "Tp24", "Tp25", "Tp26"]),
            ("p-8", ["Tp0S", "Tp0T", "Tp0U", "Tp27", "Tp28", "Tp29"]),
            ("p-9", ["Tp0W", "Tp0X", "Tp0Y", "Tp2A", "Tp2B", "Tp2C"]),
            ("p-10", ["Tp0a", "Tp0b", "Tp0c", "Tp2D", "Tp2E", "Tp2G"])
        ]
        let cpuGroups = (efficiencyTriplets.enumerated().map { index, keys in
            group("e-\(index)", .cpuCore, keys: keys, evidence: .communityMapped,
                  reference: "iSMC M4 Pro E-core triplet; max per group",
                  aggregation: .maximum)
        } + performancePairs.map { id, keys in
            group(id, .cpuCore, keys: keys, evidence: .communityMapped,
                  reference: "iSMC M4 Pro core: bank A + bank B triplet; 40.0 parked bank is dropped",
                  aggregation: .maximum)
        })
        // iSMC numbers these as separate GPU groups (GPU 3–8, 11–26), not as
        // probe+max pairs. Keep one group per key until a dump proves a pair.
        let gpuKeys = ["Tg04", "Tg05", "Tg0K", "Tg0L", "Tg0R", "Tg0S",
                       "Tg0X", "Tg0Y", "Tg0d", "Tg0e", "Tg0j", "Tg0k",
                       "Tg0y", "Tg0z", "Tg1E", "Tg1F", "Tg1U", "Tg1V",
                       "Tg1c", "Tg1d", "Tg1k", "Tg1l"]
        return SensorCapabilityCatalog(
            identity: identity,
            cpuPlan: plan(.cpuCore, cpuGroups, evidence: .communityMapped,
                          notes: "M4 Pro two-bank P cores merged per core; E cores are Te04–06 and Te0R–T. The parked bank's 40.0 is dropped per group. Still needs a Mac16,8 load dump for final acceptance."),
            gpuPlan: plan(.gpuCluster,
                          singleKeyGroups(.gpuCluster, keys: gpuKeys, evidence: .communityMapped,
                                          reference: "iSMC report-m4-pro-4 (Mac16,8) GPU groups"),
                          evidence: .communityMapped,
                          notes: "iSMC numbers these as separate GPU groups; Tf* and the Stats base-only keys are not used."),
            batteryTemperatureKeys: ["TB0T", "TB1T", "TB2T"]
        )
    }

    /// M4 base (Mac16,12/10): four E clusters and eight P triplets for four
    /// P cores. iSMC marks all eight P triplets live in its base dumps.
    private static func m4Base(_ identity: MachineIdentity) -> SensorCapabilityCatalog {
        let efficiency = [["Te04", "Te05", "Te06"], ["Te0R", "Te0S", "Te0T"],
                          ["Te08", "Te09", "Te0A"], ["Te0G", "Te0H", "Te0I"]]
        let performance = [
            ["Tp00", "Tp01", "Tp02"], ["Tp04", "Tp05", "Tp06"],
            ["Tp08", "Tp09", "Tp0A"], ["Tp0C", "Tp0D", "Tp0E"],
            ["Tp0U", "Tp0V", "Tp0W"], ["Tp0X", "Tp0Y", "Tp0Z"],
            ["Tp0a", "Tp0b", "Tp0c"], ["Tp0d", "Tp0e", "Tp0f"]
        ]
        let cpuGroups = (efficiency + performance).enumerated().map { index, keys in
            group("m4-base-\(index)", .cpuCore, keys: keys, evidence: .candidate,
                  reference: "iSMC M4 base report (Mac16,12/10); triplet max",
                  aggregation: .maximum)
        }
        let gpuPairs = [["Tg0C", "Tg0D"], ["Tg0G", "Tg0H"], ["Tg0K", "Tg0L"],
                        ["Tg0O", "Tg0P"], ["Tg0U", "Tg0V"], ["Tg0X", "Tg0Y"],
                        ["Tg0d", "Tg0e"], ["Tg0j", "Tg0k"], ["Tg0m", "Tg0n"]]
        let gpuGroups = gpuPairs.enumerated().map { index, keys in
            group("m4-base-gpu-\(index)", .gpuCluster, keys: keys, evidence: .candidate,
                  reference: "iSMC M4 base GPU pair (probe+max); max per pair",
                  aggregation: .maximum)
        }
        return SensorCapabilityCatalog(
            identity: identity,
            cpuPlan: plan(.cpuCore, cpuGroups, evidence: .candidate,
                          notes: "iSMC M4 base layout; eight P triplets represent four P cores, so P is weighted by zone, not by core."),
            gpuPlan: plan(.gpuCluster, gpuGroups, evidence: .candidate,
                          notes: "iSMC M4 base nine GPU pairs; missing keys are skipped."),
            batteryTemperatureKeys: ["TB0T", "TB1T", "TB2T"]
        )
    }

    /// M4 Max (Mac16,9): iSMC's only dump is idle, so this is a candidate
    /// layout. P cores 1–10 use the same two alternating banks as the Pro;
    /// cores 11–12 are Tp0d–0f / Tp0g–0k with Tp2I–2N as the second bank.
    private static func m4Max(_ identity: MachineIdentity) -> SensorCapabilityCatalog {
        let efficiency = [["Te04", "Te05", "Te06"], ["Te0R", "Te0S", "Te0T"]]
        let performance = [
            ["Tp00", "Tp01", "Tp02", "Tp1i", "Tp1j", "Tp1k"],
            ["Tp04", "Tp05", "Tp06", "Tp1m", "Tp1n", "Tp1o"],
            ["Tp08", "Tp09", "Tp0A", "Tp1q", "Tp1t", "Tp1u"],
            ["Tp0C", "Tp0D", "Tp0E", "Tp1v", "Tp1w", "Tp1x"],
            ["Tp0G", "Tp0H", "Tp0I", "Tp1y", "Tp1z", "Tp20"],
            ["Tp0K", "Tp0L", "Tp0M", "Tp21", "Tp22", "Tp23"],
            ["Tp0O", "Tp0P", "Tp0Q", "Tp24", "Tp25", "Tp26"],
            ["Tp0S", "Tp0T", "Tp0U", "Tp27", "Tp28", "Tp29"],
            ["Tp0W", "Tp0X", "Tp0Y", "Tp2A", "Tp2B", "Tp2C"],
            ["Tp0a", "Tp0b", "Tp0c", "Tp2D", "Tp2E", "Tp2G"],
            ["Tp0d", "Tp0e", "Tp0f", "Tp2I", "Tp2J", "Tp2K"],
            ["Tp0g", "Tp0i", "Tp0k", "Tp2L", "Tp2M", "Tp2N"]
        ]
        let cpuGroups = (efficiency.enumerated().map { index, keys in
            group("m4-max-e-\(index)", .cpuCore, keys: keys, evidence: .candidate,
                  reference: "iSMC M4 Max E triplet; max per group",
                  aggregation: .maximum)
        } + performance.enumerated().map { index, keys in
            group("m4-max-p-\(index)", .cpuCore, keys: keys, evidence: .candidate,
                  reference: "iSMC M4 Max bank A+B triplet; parked 40.0 dropped per group",
                  aggregation: .maximum)
        })
        let gpuSingles = ["Tg04", "Tg05", "Tg0K", "Tg0L", "Tg0R", "Tg0S",
                          "Tg0X", "Tg0Y", "Tg0d", "Tg0e", "Tg0j", "Tg0k",
                          "Tg0y", "Tg0z", "Tg1E", "Tg1F", "Tg1U", "Tg1V",
                          "Tg1c", "Tg1d", "Tg1k", "Tg1l"]
        let gpuPairs = [["Tg21", "Tg22"], ["Tg2H", "Tg2I"], ["Tg2P", "Tg2Q"],
                        ["Tg2X", "Tg2Y"], ["Tg2f", "Tg2g"], ["Tg2n", "Tg2o"],
                        ["Tg33", "Tg34"], ["Tg3J", "Tg3K"], ["Tg3Z", "Tg3a"],
                        ["Tg3h", "Tg3i"], ["Tg3p", "Tg3q"]]
        let gpuGroups = gpuSingles.enumerated().map { index, key in
            group("m4-max-gpu-\(index)", .gpuCluster, keys: [key], evidence: .candidate,
                  reference: "iSMC M4 Max GPU group")
        } + gpuPairs.enumerated().map { index, keys in
            group("m4-max-gpup-\(index)", .gpuCluster, keys: keys, evidence: .candidate,
                  reference: "iSMC M4 Max GPU pair; max per pair",
                  aggregation: .maximum)
        }
        return SensorCapabilityCatalog(
            identity: identity,
            cpuPlan: plan(.cpuCore, cpuGroups, evidence: .candidate,
                          notes: "iSMC M4 Max candidate layout; upstream has only an idle dump."),
            gpuPlan: plan(.gpuCluster, gpuGroups, evidence: .candidate,
                          notes: "iSMC M4 Max GPU groups: 22 independent groups plus 11 probe+max pairs."),
            batteryTemperatureKeys: ["TB0T", "TB1T", "TB2T"]
        )
    }

    // MARK: - M5

    private static func m5(_ identity: MachineIdentity) -> SensorCapabilityCatalog {
        // #358 / 1.10.3 verified table: 6 super + 12 performance CPU keys and
        // 8 GPU keys, all capability-probed. This is the authority for M5; do
        // not replace it with an unreleased open-source layout.
        let cpuKeys = ["Tp00", "Tp04", "Tp08", "Tp0C", "Tp0G", "Tp0K",
                       "Tp0O", "Tp0R", "Tp0U", "Tp0X", "Tp0a", "Tp0d", "Tp0g",
                       "Tp0j", "Tp0m", "Tp0p", "Tp0u", "Tp0y"]
        let gpuKeys = ["Tg0U", "Tg0X", "Tg0d", "Tg0g", "Tg0j", "Tg1Y", "Tg1c", "Tg1g"]
        return SensorCapabilityCatalog(
            identity: identity,
            cpuPlan: plan(.cpuCore,
                          singleKeyGroups(.cpuCore, keys: cpuKeys, evidence: .communityMapped,
                                          reference: "M5 table verified in 1.10.3 (#358), Stats source"),
                          evidence: .communityMapped,
                          notes: "Unknown keys are skipped by the capability probe; do not borrow M4/M3 keys."),
            gpuPlan: plan(.gpuCore,
                          singleKeyGroups(.gpuCore, keys: gpuKeys, evidence: .communityMapped,
                                          reference: "M5 GPU table verified in 1.10.3 (#358)"),
                          evidence: .communityMapped,
                          notes: "Eight GPU keys, capability-probed."),
            batteryTemperatureKeys: ["TB0T", "TB1T", "TB2T"]
        )
    }

    // MARK: - M6

    private static func m6(_ identity: MachineIdentity) -> SensorCapabilityCatalog {
        // #358 / 1.10.3 verified table: 12 performance + 6 efficiency keys and
        // 12 GPU keys. Keep the published behavior; missing keys are skipped.
        let cpuKeys = ["Tp0j", "Tp0g", "Tp09", "Tp07",
                       "Tp0m", "Tp0L", "Tp0I", "Tp0d", "Tp0E", "Tp0G", "Tp0b", "Tp05",
                       "Te07", "Te08", "Te09", "Te0c", "Te0h", "Te0i"]
        let gpuKeys = ["Tg1e", "Tg0d", "Tg0c", "Tg0b", "Tg1c", "Tg1d",
                       "Tg07", "Tg1f", "Tg09", "Tg0a", "Tg1g", "Tg1h"]
        return SensorCapabilityCatalog(
            identity: identity,
            cpuPlan: plan(.cpuCore,
                          singleKeyGroups(.cpuCore, keys: cpuKeys, evidence: .communityMapped,
                                          reference: "M6 table verified in 1.10.3 (#358)"),
                          evidence: .communityMapped,
                          notes: "Published M6 table; unavailable keys are skipped rather than borrowing another generation."),
            gpuPlan: plan(.gpuCore,
                          singleKeyGroups(.gpuCore, keys: gpuKeys, evidence: .communityMapped,
                                          reference: "M6 GPU table verified in 1.10.3 (#358)"),
                          evidence: .communityMapped,
                          notes: "Twelve GPU keys, capability-probed."),
            batteryTemperatureKeys: ["TB0T", "TB1T", "TB2T"]
        )
    }

    // MARK: - A18 Pro

    private static func a18Pro(_ identity: MachineIdentity) -> SensorCapabilityCatalog {
        let performanceGroups = [
            group("performance-0", .cpuCore, keys: ["Tp00", "Tp01", "Tp02"], evidence: .communityMapped,
                  reference: "iSMC A18 Pro P-core triplet"),
            group("performance-1", .cpuCore, keys: ["Tp04", "Tp05", "Tp06"], evidence: .communityMapped,
                  reference: "iSMC A18 Pro P-core triplet")
        ]
        let efficiencyGroups = [
            group("efficiency-0", .cpuEfficiencyCluster, keys: ["Te04", "Te05", "Te06"], evidence: .communityMapped,
                  reference: "iSMC A18 Pro E-core triplet"),
            group("efficiency-1", .cpuEfficiencyCluster, keys: ["Te0R", "Te0S", "Te0T"], evidence: .communityMapped,
                  reference: "iSMC A18 Pro E-core triplet"),
            group("efficiency-2", .cpuEfficiencyCluster, keys: ["Tp0l", "Tp0m", "Tp0n"], evidence: .candidate,
                  reference: "iSMC A18 Pro E-core Tp triplet"),
            group("efficiency-3", .cpuEfficiencyCluster, keys: ["Tp0o", "Tp0q", "Tp0t"], evidence: .candidate,
                  reference: "iSMC A18 Pro E-core Tp triplet")
        ]
        let gpuGroups = [
            group("gpu-0", .gpuCluster, keys: ["Tg04", "Tg05"], evidence: .communityMapped,
                  reference: "iSMC A18 Pro GPU pair"),
            group("gpu-1", .gpuCluster, keys: ["Tg0C", "Tg0D"], evidence: .communityMapped,
                  reference: "iSMC A18 Pro GPU pair"),
            group("gpu-2", .gpuCluster, keys: ["Tg0K", "Tg0L"], evidence: .communityMapped,
                  reference: "iSMC A18 Pro GPU pair"),
            group("gpu-3", .gpuCluster, keys: ["Tg0d", "Tg0e"], evidence: .communityMapped,
                  reference: "iSMC A18 Pro GPU pair")
        ]
        return SensorCapabilityCatalog(
            identity: identity,
            cpuPlan: plan(.cpuCore, performanceGroups + efficiencyGroups, evidence: .communityMapped,
                          notes: "A18 Pro 2P+4E layout. Unknown A-series chips never inherit this plan."),
            gpuPlan: plan(.gpuCluster, gpuGroups, evidence: .communityMapped,
                          notes: "Four A18 Pro GPU probe pairs; PBwo is the expected backlight rail."),
            batteryTemperatureKeys: ["TB0T", "TB1T", "TB2T"]
        )
    }

    // MARK: - Unknown

    private static func unknown(_ identity: MachineIdentity) -> SensorCapabilityCatalog {
        SensorCapabilityCatalog(
            identity: identity,
            cpuPlan: plan(.cpuCore, [], evidence: .unsupported,
                          notes: "Unknown chip: no key is assumed to mean a temperature."),
            gpuPlan: plan(.gpuCore, [], evidence: .unsupported,
                          notes: "Unknown chip: no key is assumed to mean a temperature."),
            batteryTemperatureKeys: []
        )
    }
}

/// Caches which candidate keys actually answered. A key that failed is not
/// retried on every two-second tick; failures back off, and a wake/reset clears
/// the negative state so a transient SMC failure does not hide a sensor for the
/// rest of the session.
final class SensorCapabilityCache: @unchecked Sendable {
    struct Entry: Equatable, Sendable {
        var failures: Int = 0
        var nextProbeAt: Date = .distantPast
        var wasReadable: Bool = false
        var lastType: UInt32?
        var lastSuccessAt: Date?
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private let backoff: [TimeInterval]

    init(backoff: [TimeInterval] = [30, 120, 600, 1800, 3600]) {
        self.backoff = backoff
    }

    func shouldProbe(_ key: String, at now: Date) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[key] else { return true }
        if entry.wasReadable { return true }
        return now >= entry.nextProbeAt
    }

    func record(_ key: String, value: Double?, type: UInt32? = nil, at now: Date) {
        lock.lock()
        defer { lock.unlock() }
        var entry = entries[key] ?? Entry()
        if value != nil {
            entry.failures = 0
            entry.wasReadable = true
            entry.nextProbeAt = .distantPast
            entry.lastSuccessAt = now
            if let type { entry.lastType = type }
        } else {
            entry.failures += 1
            let delay: TimeInterval
            if backoff.isEmpty {
                delay = 60
            } else {
                delay = backoff[min(entry.failures - 1, backoff.count - 1)]
            }
            entry.nextProbeAt = now.addingTimeInterval(delay)
        }
        entries[key] = entry
    }

    func reset() {
        lock.lock()
        entries.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    func entry(for key: String) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]
    }

    /// Number of keys whose last probe failed. Used by tests and diagnostics,
    /// not by the sampling path.
    var unavailableCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.values.filter { !$0.wasReadable && $0.failures > 0 }.count
    }
}
