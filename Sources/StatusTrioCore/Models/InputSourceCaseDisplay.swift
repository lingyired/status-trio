import Foundation

/// How the middle icon draws the letter case for the explicit English keyboard
/// layouts handled by `InputSourceDescriptor.applying(caseDisplay:modifiers:)`.
///
/// - `.follow` (default): `A` while Caps Lock or Shift is active, otherwise `a`.
///   This is the #279 behaviour and the only mode that needs
///   `SystemInputSourceModifierObserver`.
/// - `.uppercase` / `.lowercase`: draw a fixed letter; no modifier observer.
///
/// Every other input source — Apple Pinyin, third-party IMEs — keeps its own
/// icon and label in every mode.
enum InputSourceCaseDisplay: String, CaseIterable, Codable, Identifiable, Sendable {
    case follow
    case uppercase
    case lowercase

    var id: Self { self }

    /// Whether this mode must observe Caps Lock / Shift changes live.
    var observesModifiers: Bool { self == .follow }

    var titleKey: LocalizationKey {
        switch self {
        case .follow: .settingsInputSourceCaseFollow
        case .uppercase: .settingsInputSourceCaseUppercase
        case .lowercase: .settingsInputSourceCaseLowercase
        }
    }
}
