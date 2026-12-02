import Foundation
import ObjectiveC

/// The Night Shift surface the controller needs, injectable for tests.
@MainActor
protocol NightShiftClienting: AnyObject {
    var isSupported: Bool { get }
    /// `nil` means the client could not read the switch (ABI changed, call
    /// failed); the controller then leaves the tile in a non-committed state.
    func readEnabled() -> Bool?
    /// Applies the switch and verifies it by reading back.
    func setEnabled(_ enabled: Bool) -> Bool
}

/// `CBBlueLightStatus` layout, derived from the Objective-C method encoding
/// instead of a hard-coded struct. The client only needs the `enabled` byte (the
/// second BOOL), so this validates that the first two fields are BOOLs and
/// records where the second one starts. A future layout change that keeps the
/// prefix intact keeps working; anything else refuses instead of reading
/// unrelated memory.
struct NightShiftStatusBufferLayout: Equatable {
    let byteCount: Int
    let alignment: Int
    let enabledOffset: Int

    static func resolve(argumentType: String) -> NightShiftStatusBufferLayout? {
        argumentType.withCString { resolve(argumentType: $0) }
    }

    static func resolve(argumentType: UnsafePointer<CChar>) -> NightShiftStatusBufferLayout? {
        // Expected prefix: "^{?=BB..." (a struct with two BOOL fields first).
        let pointerMarker = CChar(UInt8(ascii: "^"))
        let structureMarker = CChar(UInt8(ascii: "{"))
        let fieldSeparator = CChar(UInt8(ascii: "="))

        guard argumentType.pointee == pointerMarker,
              argumentType.advanced(by: 1).pointee == structureMarker,
              let separatorOffset = Self.firstOffset(of: fieldSeparator, in: argumentType) else {
            return nil
        }
        // The encoder may emit `{?=...` or `{Name=...`; the body starts after
        // `=`. The status struct must begin with two BOOL fields; checking both
        // bytes before asking the runtime for sizes avoids parsing a truncated
        // encoding such as `{?=B}`.
        let firstField = argumentType.advanced(by: separatorOffset + 1)
        let secondField = firstField.advanced(by: 1)
        guard Self.isObjectiveCBoolean(firstField.pointee),
              Self.isObjectiveCBoolean(secondField.pointee) else { return nil }

        var firstSize = 0
        var firstAlignment = 0
        _ = NSGetSizeAndAlignment(firstField, &firstSize, &firstAlignment)
        var secondSize = 0
        var secondAlignment = 0
        _ = NSGetSizeAndAlignment(secondField, &secondSize, &secondAlignment)
        guard firstSize > 0, firstAlignment > 0, secondSize > 0, secondAlignment > 0 else {
            return nil
        }

        var byteCount = 0
        var alignment = 0
        _ = NSGetSizeAndAlignment(argumentType.advanced(by: 1), &byteCount, &alignment)
        let enabledOffset = Self.aligned(firstSize, to: secondAlignment)
        guard byteCount > enabledOffset,
              byteCount <= 4_096,
              alignment > 0,
              alignment <= 64 else { return nil }

        return NightShiftStatusBufferLayout(
            byteCount: byteCount,
            alignment: alignment,
            enabledOffset: enabledOffset
        )
    }

    private static func firstOffset(
        of character: CChar,
        in string: UnsafePointer<CChar>
    ) -> Int? {
        var index = 0
        while string[index] != 0 {
            if string[index] == character { return index }
            index += 1
        }
        return nil
    }

    /// Objective-C `BOOL` is `bool` (B) on arm64 and may be `char` (c) on Intel.
    private static func isObjectiveCBoolean(_ value: CChar) -> Bool {
        value == CChar(UInt8(ascii: "B")) || value == CChar(UInt8(ascii: "c"))
    }

    private static func aligned(_ offset: Int, to alignment: Int) -> Int {
        ((offset + alignment - 1) / alignment) * alignment
    }
}

/// Production client for the private CoreBrightness framework, following the
/// guarded approach used by MacTools: validate the Objective-C method
/// signatures before calling them, derive the status layout from the runtime
/// type encoding, and verify every write by reading it back.
@MainActor
final class CoreBrightnessNightShiftClient: NightShiftClienting {
    private typealias GetStatusImplementation = @convention(c) (
        AnyObject,
        Selector,
        UnsafeMutableRawPointer
    ) -> ObjCBool
    private typealias SetEnabledImplementation = @convention(c) (
        AnyObject,
        Selector,
        ObjCBool
    ) -> ObjCBool
    private typealias SupportedImplementation = @convention(c) (
        AnyObject,
        Selector
    ) -> ObjCBool

    private static let frameworkPath =
        "/System/Library/PrivateFrameworks/CoreBrightness.framework"
    private static let clientClassName = "CBBlueLightClient"

    private let client: NSObject
    private let statusSelector: Selector
    private let setEnabledSelector: Selector
    private let statusImplementation: GetStatusImplementation
    private let setEnabledImplementation: SetEnabledImplementation
    private let statusLayout: NightShiftStatusBufferLayout

    let isSupported: Bool

    /// `nil` when CoreBrightness, the class, the method signatures or the
    /// status layout cannot be validated on this system.
    static func make(
        osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> CoreBrightnessNightShiftClient? {
        guard osVersion.majorVersion >= 13,
              let bundle = Bundle(path: frameworkPath),
              bundle.load(),
              let clientClass = NSClassFromString(clientClassName) as? NSObject.Type,
              let statusMethod = class_getInstanceMethod(
                clientClass,
                NSSelectorFromString("getBlueLightStatus:")
              ),
              let setEnabledMethod = class_getInstanceMethod(
                clientClass,
                NSSelectorFromString("setEnabled:")
              ),
              method_getNumberOfArguments(statusMethod) == 3,
              method_getNumberOfArguments(setEnabledMethod) == 3,
              methodReturnsObjectiveCBoolean(statusMethod),
              methodReturnsObjectiveCBoolean(setEnabledMethod),
              methodArgumentIsObjectiveCBoolean(setEnabledMethod, index: 2),
              let statusArgumentType = method_copyArgumentType(statusMethod, 2) else {
            return nil
        }
        defer { free(statusArgumentType) }

        guard let statusLayout = NightShiftStatusBufferLayout.resolve(
            argumentType: UnsafePointer(statusArgumentType)
        ) else {
            return nil
        }

        let client = clientClass.init()
        if let supportedMethod = class_getInstanceMethod(
            clientClass,
            NSSelectorFromString("supported")
        ) {
            guard method_getNumberOfArguments(supportedMethod) == 2,
                  methodReturnsObjectiveCBoolean(supportedMethod) else {
                return nil
            }
            let supportedSelector = NSSelectorFromString("supported")
            let supportedImplementation = unsafeBitCast(
                method_getImplementation(supportedMethod),
                to: SupportedImplementation.self
            )
            guard supportedImplementation(client, supportedSelector).boolValue else {
                return nil
            }
        }

        return CoreBrightnessNightShiftClient(
            client: client,
            statusSelector: NSSelectorFromString("getBlueLightStatus:"),
            setEnabledSelector: NSSelectorFromString("setEnabled:"),
            statusImplementation: unsafeBitCast(
                method_getImplementation(statusMethod),
                to: GetStatusImplementation.self
            ),
            setEnabledImplementation: unsafeBitCast(
                method_getImplementation(setEnabledMethod),
                to: SetEnabledImplementation.self
            ),
            statusLayout: statusLayout
        )
    }

    private static func methodReturnsObjectiveCBoolean(_ method: Method) -> Bool {
        let returnType = method_copyReturnType(method)
        defer { free(returnType) }
        return returnType.pointee == CChar(UInt8(ascii: "B"))
            || returnType.pointee == CChar(UInt8(ascii: "c"))
    }

    private static func methodArgumentIsObjectiveCBoolean(
        _ method: Method,
        index: UInt32
    ) -> Bool {
        guard let argumentType = method_copyArgumentType(method, index) else { return false }
        defer { free(argumentType) }
        return argumentType.pointee == CChar(UInt8(ascii: "B"))
            || argumentType.pointee == CChar(UInt8(ascii: "c"))
    }

    private init?(
        client: NSObject,
        statusSelector: Selector,
        setEnabledSelector: Selector,
        statusImplementation: @escaping GetStatusImplementation,
        setEnabledImplementation: @escaping SetEnabledImplementation,
        statusLayout: NightShiftStatusBufferLayout
    ) {
        self.client = client
        self.statusSelector = statusSelector
        self.setEnabledSelector = setEnabledSelector
        self.statusImplementation = statusImplementation
        self.setEnabledImplementation = setEnabledImplementation
        self.statusLayout = statusLayout
        self.isSupported = true
    }

    func readEnabled() -> Bool? {
        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: statusLayout.byteCount,
            alignment: statusLayout.alignment
        )
        defer { buffer.deallocate() }
        buffer.initializeMemory(
            as: UInt8.self,
            repeating: 0,
            count: statusLayout.byteCount
        )
        guard statusImplementation(client, statusSelector, buffer).boolValue else {
            return nil
        }
        let value = buffer.load(fromByteOffset: statusLayout.enabledOffset, as: UInt8.self)
        guard value == 0 || value == 1 else { return nil }
        return value == 1
    }

    func setEnabled(_ enabled: Bool) -> Bool {
        guard setEnabledImplementation(client, setEnabledSelector, ObjCBool(enabled)).boolValue else {
            return false
        }
        return readEnabled() == enabled
    }
}

/// Owns the Night Shift switch the tile shows. It only ever reports a state the
/// client has read back; a failed write keeps the last observed state and
/// surfaces the error instead of leaving an optimistic on/off.
@MainActor
final class NightShiftController: ObservableObject {
    @Published private(set) var isEnabled = false
    @Published private(set) var isSupported: Bool
    @Published private(set) var isApplying = false
    @Published private(set) var lastError: String?

    private let client: (any NightShiftClienting)?

    init(client: (any NightShiftClienting)? = CoreBrightnessNightShiftClient.make()) {
        self.client = client
        self.isSupported = client?.isSupported ?? false
        if let client, let enabled = client.readEnabled() {
            self.isEnabled = enabled
        }
    }

    func refresh() {
        guard let client, client.isSupported, let enabled = client.readEnabled() else { return }
        isEnabled = enabled
    }

    func toggle() {
        setEnabled(!isEnabled)
    }

    func setEnabled(_ enabled: Bool) {
        guard let client, client.isSupported, !isApplying else { return }
        guard enabled != isEnabled else {
            refresh()
            return
        }
        isApplying = true
        lastError = nil
        let applied = client.setEnabled(enabled)
        if let observed = client.readEnabled() {
            isEnabled = observed
        }
        if !applied || isEnabled != enabled {
            lastError = "Night Shift did not change."
        }
        isApplying = false
    }
}
