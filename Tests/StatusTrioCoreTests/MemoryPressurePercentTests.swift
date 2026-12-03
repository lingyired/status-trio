import XCTest
@testable import StatusTrioCore

/// Pressure-percentage conversion boundaries. The sysctl read itself is a thin
/// wrapper, so the range/format guards are tested on the pure converter.
final class MemoryPressurePercentTests: XCTestCase {
    func testRawLevelConvertsToPressurePercent() {
        let cases: [(Int32, Int?)] = [
            (0, 100), (1, 99), (7, 93), (41, 59), (93, 7), (99, 1), (100, 0),
            (-1, nil), (101, nil), (1_000, nil), (Int32.max, nil), (Int32.min, nil),
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(MemoryReader.pressurePercent(fromRawLevel: raw), expected,
                           "raw \(raw)")
        }
    }

    func testLiveSysctlIsEitherNilOrInRange() {
        guard let percent = MemoryReader.pressurePercent() else { return }
        XCTAssertTrue((0...100).contains(percent))
    }
}
