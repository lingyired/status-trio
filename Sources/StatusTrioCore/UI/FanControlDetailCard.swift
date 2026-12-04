import PowerHelperProtocol
import SwiftUI

/// Translucent two-segment control (`Auto` / `Full Speed`) matching the panel's
/// Liquid Glass capsule style (`PowerModePickerRow`).
struct FanModeSegmentedControl: View {
    let selectedMode: FanControlMode?
    let tint: Color
    let isCompact: Bool
    let accessibilityTitle: String
    let accessibilityValueText: String
    let onSelect: (FanControlMode) -> Void

    @EnvironmentObject private var localization: Localization

    var body: some View {
        HStack(spacing: 0) {
            ForEach(FanControlMode.allCases, id: \.self) { option in
                let isSelected = selectedMode == option
                Button {
                    onSelect(option)
                } label: {
                    Label {
                        Text(title(for: option))
                    } icon: {
                        Image(systemName: symbol(for: option))
                    }
                    .labelStyle(.titleAndIcon)
                    .font(isCompact ? .caption2.weight(.medium) : .caption.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, isCompact ? 4 : 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    isSelected ? tint : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(
            Color.primary.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(accessibilityValueText)
    }

    private func title(for mode: FanControlMode) -> String {
        switch mode {
        case .automatic: localization.string(.fanControlModeAutomatic)
        case .max: localization.string(.fanControlModeMax)
        }
    }

    private func symbol(for mode: FanControlMode) -> String {
        switch mode {
        case .automatic: "fanblades"
        case .max: "wind"
        }
    }
}

/// Master fan-control card displayed on the Fan detail page when `controlsFans`
/// is enabled in Settings.
struct FanControlDetailCard: View {
    @ObservedObject var controller: FanControlController
    let fanCount: Int
    @Binding var isIndependent: Bool
    let tint: Color

    @EnvironmentObject private var localization: Localization

    private var unified: FanControlUnifiedSelection {
        controller.unifiedSelection(fanCount: fanCount)
    }

    private var selectedMasterMode: FanControlMode? {
        switch unified {
        case .automatic: .automatic
        case .max: .max
        case .mixed: nil
        }
    }

    private var accessibilityValueText: String {
        switch unified {
        case .automatic: localization.string(.fanControlModeAutomatic)
        case .max: localization.string(.fanControlModeMax)
        case .mixed: localization.string(.fanControlModeMixed)
        }
    }

    var body: some View {
        HardwareDetailCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(localization.string(.fanControlTitle))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    if controller.isApplying {
                        Text(localization.string(.quickActionsTileApplying))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if unified == .mixed {
                        Text(localization.string(.fanControlModeMixed))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }

                FanModeSegmentedControl(
                    selectedMode: selectedMasterMode,
                    tint: tint,
                    isCompact: false,
                    accessibilityTitle: localization.string(.fanControlTitle),
                    accessibilityValueText: accessibilityValueText,
                    onSelect: { mode in
                        guard controller.canControlFans || mode == .automatic else { return }
                        controller.setAllFans(mode)
                    }
                )

                if fanCount >= 2 {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 1)
                        .padding(.vertical, 1)

                    HStack(spacing: 8) {
                        Text(localization.string(.fanControlIndependent))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Toggle("", isOn: $isIndependent)
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .labelsHidden()
                            .accessibilityLabel(localization.string(.fanControlIndependent))
                    }
                }

                if let reason = controller.unavailableReason {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: reason == .helperNeedsUpdate
                            ? "arrow.triangle.2.circlepath"
                            : "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                        Text(localization.string(reason.localizationKey))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let code = controller.failureCode {
                    Text(localization.format(.fanControlFailureFormat, code))
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(controller.failureDetail ?? code)
                }
            }
        }
        .onAppear {
            controller.refreshModesIfNeeded()
        }
    }
}

/// Per-fan mode switch embedded inside an individual fan card when independent
/// multi-fan control is turned on.
struct FanPerItemControlRow: View {
    @ObservedObject var controller: FanControlController
    let fanIndex: Int
    let fanTitle: String
    let tint: Color

    @EnvironmentObject private var localization: Localization

    private var mode: FanControlMode {
        controller.mode(forFan: fanIndex)
    }

    var body: some View {
        FanModeSegmentedControl(
            selectedMode: mode,
            tint: tint,
            isCompact: true,
            accessibilityTitle: fanTitle,
            accessibilityValueText: mode == .max
                ? localization.string(.fanControlModeMax)
                : localization.string(.fanControlModeAutomatic),
            onSelect: { requested in
                guard controller.canControlFans || requested == .automatic else { return }
                controller.setFan(fanIndex, mode: requested)
            }
        )
        .padding(.top, 2)
    }
}
