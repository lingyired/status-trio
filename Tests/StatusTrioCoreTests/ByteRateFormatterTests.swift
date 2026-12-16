import XCTest
@testable import StatusTrioCore

final class ByteRateFormatterTests: XCTestCase {
    private func display(_ bytes: Double) -> String? {
        ByteRateFormatter.format(bytesPerSecond: bytes).map { "\($0.valueText) \($0.unitText)" }
    }

    func testZeroAndSubKilobyteKeepBytePrecision() {
        XCTAssertEqual(display(0), "0 B/s")
        XCTAssertEqual(display(24), "24 B/s")
        XCTAssertEqual(display(999), "999 B/s")
        XCTAssertEqual(display(999.8), "1 KB/s")
        XCTAssertEqual(display(1_000), "1 KB/s")
    }

    func testKilobyteRangeUsesWholeNumbers() {
        XCTAssertEqual(display(456_000), "456 KB/s")
        XCTAssertEqual(display(999_000), "999 KB/s")
        XCTAssertEqual(display(999_600), "1.0 MB/s")
    }

    func testMegabyteRangeBelow100UsesOneDecimal() {
        XCTAssertEqual(display(1_000_000), "1.0 MB/s")
        XCTAssertEqual(display(12_500_000), "12.5 MB/s")
        XCTAssertEqual(display(99_900_000), "99.9 MB/s")
        XCTAssertEqual(display(99_960_000), "100 MB/s")
    }

    func testMegabyteRange100To1000UsesWholeNumbers() {
        XCTAssertEqual(display(125_000_000), "125 MB/s")
        XCTAssertEqual(display(999_400_000), "999 MB/s")
    }

    func testGigabyteAndTerabyteRange() {
        XCTAssertEqual(display(1_300_000_000), "1.3 GB/s")
        XCTAssertEqual(display(12_500_000_000), "12.5 GB/s")
        XCTAssertEqual(display(2_000_000_000_000), "2.0 TB/s")
    }

    func testCompactStyleKeepsTheSlash() {
        XCTAssertEqual(ByteRateFormatter.text(bytesPerSecond: 0, style: .compact), "0B/s")
        XCTAssertEqual(ByteRateFormatter.text(bytesPerSecond: 456_000, style: .compact), "456K/s")
        XCTAssertEqual(ByteRateFormatter.text(bytesPerSecond: 12_500_000, style: .compact), "12.5M/s")
        XCTAssertEqual(ByteRateFormatter.text(bytesPerSecond: 2_000_000_000_000, style: .compact), "2.0T/s")
    }

    func testMinimalStyleDropsTheSlash() {
        XCTAssertEqual(ByteRateFormatter.text(bytesPerSecond: 456_000, style: .minimal), "456K")
        XCTAssertEqual(ByteRateFormatter.text(bytesPerSecond: 12_500_000, style: .minimal), "12.5M")
        XCTAssertEqual(ByteRateFormatter.text(bytesPerSecond: 1_300_000_000, style: .minimal), "1.3G")
        XCTAssertEqual(ByteRateFormatter.text(bytesPerSecond: 2_000_000_000_000, style: .minimal), "2.0T")
    }

    func testCompactStylesNeverRetypeTheUnitAsAWord() {
        // The single letter is a suffix: no space between number and unit.
        XCTAssertEqual(ByteRateFormatter.format(bytesPerSecond: 12_500_000, style: .compact)?.combined, "12.5M/s")
        XCTAssertEqual(ByteRateFormatter.format(bytesPerSecond: 12_500_000, style: .minimal)?.combined, "12.5M")
    }

    func testSpokenTextStaysStandardWhateverTheStyle() {
        XCTAssertEqual(ByteRateFormatter.spokenText(bytesPerSecond: 12_500_000), "12.5 MB/s")
    }

    func testUndisplayableValuesReturnNil() {
        XCTAssertNil(ByteRateFormatter.format(bytesPerSecond: -1))
        XCTAssertNil(ByteRateFormatter.format(bytesPerSecond: .nan))
        XCTAssertNil(ByteRateFormatter.format(bytesPerSecond: .infinity))
        XCTAssertNil(ByteRateFormatter.text(bytesPerSecond: -5))
    }

    func testCompactGlyphUsesSameUnitSelection() {
        XCTAssertEqual(ByteRateFormatter.minimal(bytesPerSecond: 456_000), "456K")
        XCTAssertEqual(ByteRateFormatter.minimal(bytesPerSecond: 12_500_000), "12.5M")
        XCTAssertEqual(ByteRateFormatter.minimal(bytesPerSecond: 1_300_000_000), "1.3G")
        XCTAssertEqual(ByteRateFormatter.minimal(bytesPerSecond: 2_000_000_000_000), "2.0T")
        XCTAssertEqual(ByteRateFormatter.minimal(bytesPerSecond: 0), "0B")
    }
}
