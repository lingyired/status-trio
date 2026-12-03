import SwiftUI

extension ChargeToFullNowPresentation {
    /// Whether the action area should occupy space at all. An unavailable action
    /// shows no button and no explanation — it is hidden entirely rather than
    /// occupying a row with an "unavailable" notice.
    var showsActionArea: Bool {
        showsButton
    }
}

/// The Charge to Full Now row shared by the battery summary and the battery
/// details page. Keeping one view guarantees both surfaces use the same label,
/// progress, cancel action and error notices.
struct ChargeToFullNowActionView: View {
    @EnvironmentObject private var localization: Localization
    let presentation: ChargeToFullNowPresentation
    let onAction: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if presentation.showsButton {
                ChargeActionButton(
                    icon: actionIcon,
                    label: actionLabel,
                    isBusy: presentation.isApplying || presentation.isCancelling,
                    isEnabled: isActionEnabled,
                    action: onAction
                )
            }

            switch presentation {
            case .failed:
                notice(.batteryActionChargeToFullNowFailed)
            case .unavailable:
                // Unavailable actions are hidden entirely (see showsActionArea);
                // no explanatory notice is rendered.
                EmptyView()
            case .cancelFailed:
                notice(
                    localization.string(
                        .batteryActionCancelChargeToFullNowFailed
                    )
                )
            case .hidden,
                 .available,
                 .applying,
                 .chargingToFull,
                 .chargingToFullWithoutCancel,
                 .cancelling:
                EmptyView()
            }
        }
    }

    private var actionLabel: String {
        switch presentation {
        case .applying:
            localization.string(.batteryActionChargeToFullNowApplying)
        case .chargingToFull, .cancelFailed:
            localization.string(.batteryActionCancelChargeToFullNow)
        case .chargingToFullWithoutCancel:
            localization.string(.batteryActionChargeToFullNowCharging)
        case .cancelling:
            localization.string(.batteryActionCancelChargeToFullNowApplying)
        case .hidden, .available, .failed, .unavailable:
            localization.string(.batteryActionChargeToFullNow)
        }
    }

    /// Mirrors the button's disabled state so the hover sheen only appears on
    /// a button the user can actually press.
    private var isActionEnabled: Bool {
        !(presentation.isApplying
            || presentation.isCancelling
            || presentation == .chargingToFullWithoutCancel)
    }

    private var actionIcon: String? {
        switch presentation {
        case .available, .failed:
            "bolt.fill"
        case .chargingToFull:
            "xmark"
        case .hidden,
             .applying,
             .chargingToFullWithoutCancel,
             .unavailable,
             .cancelling,
             .cancelFailed:
            nil
        }
    }

    private func notice(_ key: LocalizationKey) -> some View {
        notice(localization.string(key), color: .red)
    }

    private func notice(
        _ text: String,
        color: Color = .red,
        showsIcon: Bool = true
    ) -> some View {
        Group {
            if showsIcon {
                Label(
                    text,
                    systemImage: "exclamationmark.triangle.fill"
                )
            } else {
                Text(text)
            }
        }
        .font(.caption2)
        .foregroundStyle(color)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One action button shared by the macOS 26+ and legacy charge-to-full rows.
/// The underlying start/cancel logic differs; the button, icon, label weight,
/// height and surface do not.
struct ChargeActionButton: View {
    @Environment(\.statusPanelMediumTextEnabled) private var panelMediumText
    @Environment(\.panelCardSurfaceStyle) private var cardStyle
    @Environment(\.colorScheme) private var scheme

    let icon: String?
    let label: String
    var isBusy = false
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 14, height: 14)
                } else if let icon {
                    Image(systemName: icon)
                        .frame(width: 14, height: 14)
                }

                Text(label)
                    .font(.caption.weight(panelMediumText ? .medium : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Spacer(minLength: 0)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 28)
            .modifier(
                ChargeActionSurface(
                    cardStyle: cardStyle,
                    scheme: scheme,
                    isInteractive: isEnabled && !isBusy
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || isBusy)
        .accessibilityLabel(label)
    }
}

/// Panel-aware surface for the Charge to Full Now action: interactive native
/// glass on Liquid Glass, a light wash over the frosted panel, and an opaque
/// adaptive base on solid — with a 10pt corner aligned to the cards.
struct ChargeActionSurface: ViewModifier {
    let cardStyle: PanelCardSurfaceStyle
    let scheme: ColorScheme
    /// Only a button the user can actually press earns the hover sheen.
    let isInteractive: Bool

    @State private var isHovering = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    /// The liquid-glass gloss kept in sync with the quick-action pills: a
    /// faint white fill plus a brighter rim, revealed only while the pointer
    /// rests on an enabled button.
    private var showsHoverGloss: Bool {
        isInteractive && isHovering
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        surface(content)
            .overlay {
                if showsHoverGloss {
                    shape.fill(Color.white.opacity(0.06))
                        .overlay {
                            shape.strokeBorder(
                                Color.white.opacity(0.22),
                                lineWidth: 1
                            )
                        }
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: 0.12), value: showsHoverGloss)
            .onHover { hovering in
                if isInteractive {
                    isHovering = hovering
                } else {
                    isHovering = false
                }
            }
    }

    @ViewBuilder
    private func surface(_ content: Content) -> some View {
        switch cardStyle {
        case .glass:
            if #available(macOS 26.0, *), PanelCardSurfaceExperiment.useNative {
                content.glassEffect(.regular.interactive(), in: shape)
            } else {
                content
                    .background(shape.fill(Color.secondary.opacity(0.08)))
                    .overlay { shape.strokeBorder(Color.secondary.opacity(0.12)) }
            }
        case .material:
            content
                .background(shape.fill(Color.secondary.opacity(0.10)))
                .overlay { shape.strokeBorder(Color.secondary.opacity(0.14)) }
        case .solid:
            content
                .background(shape.fill(Color.secondary.opacity(0.06)))
                .background(shape.fill(PanelCardSurfaceStyle.solidBase(scheme: scheme)))
                .overlay { shape.strokeBorder(Color.secondary.opacity(0.18)) }
        }
    }
}
