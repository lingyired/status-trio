import Foundation

struct KeyDisplayConfiguration: Codable, Equatable, Sendable {
    enum Mode: String, CaseIterable, Codable, Sendable {
        case command, modified, all

        var titleKey: LocalizationKey {
            switch self {
            case .command: .keyDisplayCommand
            case .modified: .keyDisplayModified
            case .all: .keyDisplayAll
            }
        }
    }

    enum Corner: String, CaseIterable, Codable, Sendable {
        case left, right

        var titleKey: LocalizationKey { self == .left ? .keyDisplayLeft : .keyDisplayRight }
    }

    static let fontSizeRange: ClosedRange<Double> = 14...42
    static let durationRange: ClosedRange<Double> = 0.5...5

    var mode: Mode = .modified
    var corner: Corner = .left
    var fontSize = 22.0
    var duration = 1.5
    var textColor: IconRGBA = .white
    var backgroundColor = IconRGBA(red: 0.08, green: 0.08, blue: 0.10, alpha: 0.94)
    var showsMouse = false

    var isValid: Bool {
        Self.fontSizeRange.contains(fontSize) && Self.durationRange.contains(duration)
            && textColor == textColor.normalized() && backgroundColor == backgroundColor.normalized()
    }

    var transferValue: SettingsTransferValue {
        // The preference consists entirely of finite Codable values validated by the store.
        guard let data = try? JSONEncoder().encode(self),
              let value = try? JSONDecoder().decode(SettingsTransferValue.self, from: data) else { return .null }
        return value
    }

    static func decode(_ data: Data) -> Self? {
        guard let configuration = try? JSONDecoder().decode(Self.self, from: data), configuration.isValid else { return nil }
        return configuration
    }

    static func decode(_ value: SettingsTransferValue) -> Self? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return decode(data)
    }
}
