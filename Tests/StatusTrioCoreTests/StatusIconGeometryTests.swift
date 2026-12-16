import CoreGraphics
import Foundation
import XCTest
@testable import StatusTrioCore

final class StatusIconGeometryTests: XCTestCase {
    private let wifiOuterBounds = CGRect(
        x: 38.496939589591584,
        y: 47.3,
        width: 42.00612082081681,
        height: 8.19931024296119
    )
    private let wifiMiddleBounds = CGRect(
        x: 47.00158115911029,
        y: 60.39,
        width: 24.996837681779425,
        height: 4.860369269012708
    )

    func testBatteryPathsStayInsideCanvas() {
        let track = StatusIconGeometry.batteryTrack()
        let fill = StatusIconGeometry.batteryFill(progress: 0.5)

        XCTAssertTrue(StatusIconGeometry.canvas.contains(track.boundingBox))
        XCTAssertTrue(StatusIconGeometry.canvas.contains(fill.boundingBox))
    }

    /// The volume dots sit at fixed positions, so a bolder stroke must not close
    /// the gap between neighbours (they would read as a solid bar) or push the
    /// lowest dot against the canvas edge.
    func testVolumeDotsStaySeparateAndInsideCanvasAtEveryStrokeWidth() {
        let points = StatusIconGeometry.volumeDots()

        for style in RingStrokeStyle.allCases {
            let options = VolumeIconOptions(displayStyle: .dots, ringStrokeScale: style.scale)
            let radius = StatusIconGeometry.volumeDotRadius * CGFloat(options.dotRadiusScale)

            for (index, point) in points.enumerated() {
                let dot = CGRect(
                    x: point.x - radius,
                    y: point.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
                XCTAssertTrue(
                    StatusIconGeometry.canvas.contains(dot),
                    "\(style) dot \(index) escapes the canvas"
                )
            }

            for (index, pair) in zip(points, points.dropFirst()).enumerated() {
                let centreDistance = hypot(pair.1.x - pair.0.x, pair.1.y - pair.0.y)
                XCTAssertGreaterThanOrEqual(
                    centreDistance - radius * 2,
                    3,
                    "\(style) dots \(index) and \(index + 1) are too close to read as separate marks"
                )
            }
        }
    }

    func testBatteryFullAndHalfProgressBounds() {
        let track = StatusIconGeometry.batteryTrack()
        let fill = StatusIconGeometry.batteryFill(progress: 0.5)

        assertPathBounds(
            track,
            equals: CGRect(
                x: 7.992512326287086,
                y: 9.979664944141817,
                width: 103.00748767371292,
                height: 78.27033505585817
            )
        )
        assertPathBounds(
            fill,
            equals: CGRect(
                x: 7.992512326287086,
                y: 9.987152617854733,
                width: 51.50748767371291,
                height: 78.26284738214525
            )
        )
        XCTAssertTrue(track.boundingBox.contains(fill.boundingBox))
        assertPoint(fill.currentPoint, equals: CGPoint(x: 59.5, y: 9.987152617854733))
    }

    func testZeroBatteryHasNoFillPath() {
        XCTAssertTrue(StatusIconGeometry.batteryFill(progress: 0).isEmpty)
    }

    func testBatteryChargingBoltBounds() {
        let bolt = StatusIconGeometry.batteryChargingBolt()

        XCTAssertFalse(bolt.isEmpty)
        XCTAssertEqual(StatusIconGeometry.batteryValueBaseline(fontSize: 20), CGPoint(x: 59.5, y: 17))
        XCTAssertEqual(StatusIconGeometry.batteryValueBaseFontSize, 20, accuracy: 0.01)
        XCTAssertEqual(
            StatusIconGeometry.batteryChargingBoltCalibration,
            220.0 / 180.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(StatusIconGeometry.batteryValueBaseline(fontSize: 32), CGPoint(x: 59.5, y: 24))
        assertPathBounds(
            bolt,
            equals: CGRect(x: 51.3, y: 2.1, width: 15.9, height: 19.9),
            accuracy: 0.35
        )
    }

    func testBatteryChargingBoltScalesProportionally() {
        let base = StatusIconGeometry.batteryChargingBolt()
        let scaled = StatusIconGeometry.batteryChargingBolt(scale: 1.25)
        let baseBounds = base.boundingBoxOfPath
        let scaledBounds = scaled.boundingBoxOfPath

        let pivotY: CGFloat = 2.1
        XCTAssertEqual(
            scaledBounds.minY,
            pivotY + (baseBounds.minY - pivotY) * 1.25,
            accuracy: 0.01
        )
        XCTAssertEqual(scaledBounds.width, baseBounds.width * 1.25, accuracy: 0.05)
        XCTAssertEqual(scaledBounds.height, baseBounds.height * 1.25, accuracy: 0.05)
    }

    func testWiFiLevelBoundaries() {
        for level in [-1, 0, 1] {
            XCTAssertTrue(
                StatusIconGeometry.wifiArcs(level: level).isEmpty,
                "Level \(level) should not draw Wi-Fi arcs"
            )
        }

        let level2 = StatusIconGeometry.wifiArcs(level: 2)
        XCTAssertEqual(level2.count, 1)
        assertPathBounds(level2[0], equals: wifiMiddleBounds)

        for level in [3, 4] {
            let arcs = StatusIconGeometry.wifiArcs(level: level)
            XCTAssertEqual(arcs.count, 2)
            assertPathBounds(arcs[0], equals: wifiOuterBounds)
            assertPathBounds(arcs[1], equals: wifiMiddleBounds)
        }
    }

    func testWiFiArcBounds() {
        assertPathBounds(StatusIconGeometry.wifiOuterArc(), equals: wifiOuterBounds)

        let middleArcs = StatusIconGeometry.wifiArcs(level: 2)
        XCTAssertEqual(middleArcs.count, 1)
        assertPathBounds(middleArcs[0], equals: wifiMiddleBounds)
    }

    func testWiFiDotBounds() {
        assertPathBounds(
            StatusIconGeometry.wifiDot(),
            equals: CGRect(x: 52.35, y: 69.9, width: 14.3, height: 11.05)
        )
    }

    func testWiFiOffSlashBounds() {
        assertPathBounds(
            StatusIconGeometry.wifiOffSlash(),
            equals: CGRect(x: 39, y: 46, width: 42, height: 33)
        )
    }

    func testSpecialWiFiOverlayBounds() {
        let wedgeBounds = CGRect(
            x: 38.496939589591584,
            y: 47.3,
            width: 42.00612082081681,
            height: 30.15
        )

        let temporaryWedge = StatusIconGeometry.temporaryWedge()
        let temporaryScreenOutline = StatusIconGeometry.temporaryScreenOutline()
        let temporaryScreenStand = StatusIconGeometry.temporaryScreenStand()
        let sharedWedge = StatusIconGeometry.sharedWedge()
        let sharedArrowCutout = StatusIconGeometry.sharedArrowCutout()

        XCTAssertFalse(temporaryWedge.isEmpty)
        XCTAssertFalse(temporaryScreenOutline.isEmpty)
        XCTAssertFalse(temporaryScreenStand.isEmpty)
        XCTAssertFalse(sharedWedge.isEmpty)
        XCTAssertFalse(sharedArrowCutout.isEmpty)

        assertPathBounds(temporaryWedge, equals: wedgeBounds)
        assertPathBounds(
            temporaryScreenOutline,
            equals: CGRect(x: 50.5, y: 53.5, width: 18, height: 12)
        )
        assertPathBounds(
            temporaryScreenStand,
            equals: CGRect(x: 56, y: 65.5, width: 7, height: 5)
        )
        assertPathBounds(sharedWedge, equals: wedgeBounds)
        assertPathBounds(
            sharedArrowCutout,
            equals: CGRect(x: 51.5, y: 51.5, width: 16, height: 21)
        )
    }

    func testNoInternetOverlayBounds() {
        let overlay = StatusIconGeometry.noInternetOverlay()

        assertPathBounds(
            overlay.stem,
            equals: CGRect(x: 59.5, y: 54.5, width: 0, height: 12.5)
        )
        assertPathBounds(
            overlay.dot,
            equals: CGRect(x: 56.9, y: 72.9, width: 5.2, height: 5.2)
        )
    }

    func testHotspotOverlayBounds() {
        let paths = StatusIconGeometry.hotspotOverlay()
        XCTAssertEqual(paths.count, 3)

        assertPathBounds(paths[0], equals: CGRect(x: 41, y: 50, width: 13, height: 16))
        assertPathBounds(paths[1], equals: CGRect(x: 65, y: 50, width: 13, height: 16))
        assertPathBounds(paths[2], equals: CGRect(x: 51, y: 58, width: 17, height: 0))
    }

    func testEthernetMarkMatchesAttachedSVGGeometry() {
        let chevrons = StatusIconGeometry.ethernetChevrons()
        let dots = StatusIconGeometry.ethernetDots()

        XCTAssertEqual(chevrons.count, 2)
        XCTAssertFalse(chevrons[0].isEmpty)
        XCTAssertFalse(chevrons[1].isEmpty)
        assertPathBounds(
            chevrons[0],
            equals: CGRect(
                x: 33.94332998996991,
                y: 53.64292878635908,
                width: 12.357071213640918,
                height: 24.71414242728184
            )
        )
        assertPathBounds(
            chevrons[1],
            equals: CGRect(
                x: 72.69959879638917,
                y: 53.64292878635908,
                width: 12.357071213640896,
                height: 24.71414242728184
            )
        )

        XCTAssertEqual(dots.count, 3)
        assertPoint(dots[0], equals: CGPoint(x: 49.726680040120364, y: 66))
        assertPoint(dots[1], equals: CGPoint(x: 59.5, y: 66))
        assertPoint(dots[2], equals: CGPoint(x: 69.27331995987964, y: 66))
        XCTAssertEqual(StatusIconGeometry.ethernetStrokeWidth, 4.886659979939819, accuracy: 0.01)
        XCTAssertEqual(StatusIconGeometry.ethernetDotRadius, 2.4433299899699095, accuracy: 0.01)
    }

    func testVolumeDots() {
        let dots = StatusIconGeometry.volumeDots()
        let expected = [
            CGPoint(x: 33, y: 104.2),
            CGPoint(x: 50.5, y: 111.2),
            CGPoint(x: 68.5, y: 111.7),
            CGPoint(x: 86, y: 105.8)
        ]

        XCTAssertEqual(dots.count, expected.count)
        for (dot, expectedDot) in zip(dots, expected) {
            assertPoint(dot, equals: expectedDot)
        }
        XCTAssertEqual(StatusIconGeometry.volumeDotRadius, 5.5, accuracy: 0.01)
    }

    private func assertPathBounds(
        _ path: CGPath,
        equals expected: CGRect,
        accuracy: CGFloat = 0.01,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        assertBounds(path.boundingBoxOfPath, equals: expected, accuracy: accuracy, file: file, line: line)
    }

    private func assertBounds(
        _ actual: CGRect,
        equals expected: CGRect,
        accuracy: CGFloat = 0.01,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.minX, expected.minX, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: accuracy, file: file, line: line)
    }

    private func assertPoint(
        _ actual: CGPoint,
        equals expected: CGPoint,
        accuracy: CGFloat = 0.01,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.x, expected.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: accuracy, file: file, line: line)
    }

    // MARK: - Split top gap (#205)

    /// In split mode the visible arc spans the whole 0–100% scale, so progress
    /// `p` must fill `p` of the visible arc length.
    func testSplitFillProgressFillsTheVisibleArcEvenly() {
        let width = StatusIconGeometry.batteryChargingBoltTopGapWidth
        let visibleArc = StatusIconGeometry.visibleFraction(
            forProgress: 1,
            hasTopGap: true,
            topGapWidth: width
        )

        for progress in [0.0, 0.1, 0.25, 0.4, 0.5, 0.6, 0.75, 0.9, 1.0] {
            let drawn = StatusIconGeometry.splitFillProgress(
                forProgress: progress,
                hasTopGap: true,
                topGapWidth: width
            )
            let covered = StatusIconGeometry.visibleFraction(
                forProgress: drawn,
                hasTopGap: true,
                topGapWidth: width
            )
            XCTAssertEqual(covered, progress * visibleArc, accuracy: 1e-9)
        }
    }

    /// 51 and 59 used to collapse onto the gap's leading edge; split mode must
    /// give them visibly different arc ends.
    func testSplitFillProgressSeparatesLevelsThatUsedToShareTheGapEdge() {
        let width = StatusIconGeometry.batteryChargingBoltTopGapWidth
        let low = StatusIconGeometry.splitFillProgress(
            forProgress: 0.51,
            hasTopGap: true,
            topGapWidth: width
        )
        let high = StatusIconGeometry.splitFillProgress(
            forProgress: 0.59,
            hasTopGap: true,
            topGapWidth: width
        )

        XCTAssertGreaterThan(high - low, 0.01)
    }

    /// At 50% the left visible half is exactly full: the fill reaches the gap's
    /// leading edge and never crosses it.
    func testSplitFillProgressSendsHalfToTheGapEdge() {
        let width = StatusIconGeometry.batteryChargingBoltTopGapWidth
        let visibleArc = StatusIconGeometry.visibleFraction(
            forProgress: 1,
            hasTopGap: true,
            topGapWidth: width
        )
        let half = StatusIconGeometry.splitFillProgress(
            forProgress: 0.5,
            hasTopGap: true,
            topGapWidth: width
        )

        XCTAssertEqual(
            StatusIconGeometry.visibleFraction(
                forProgress: half,
                hasTopGap: true,
                topGapWidth: width
            ),
            visibleArc / 2,
            accuracy: 1e-9
        )
        // The half point stays on the visible left segment, not inside the gap.
        XCTAssertLessThan(half, StatusIconGeometry.visibleFraction(
            forProgress: 1,
            hasTopGap: true,
            topGapWidth: width
        ))
    }

    /// Matches the issue's suggested checkpoints for both gap widths (bolt/plug
    /// 50 and percentage 64): 0.5 -> gap leading edge, 0.25 -> half the left
    /// visible arc, 0.75 -> half the right visible arc, 1.0 -> closed ring.
    func testSplitFillProgressMatchesIssueCheckpointsForBothGapWidths() {
        for width in [
            StatusIconGeometry.batteryChargingBoltTopGapWidth,
            StatusIconGeometry.batteryValueTopGapWidth,
        ] {
            let visibleArc = StatusIconGeometry.visibleFraction(
                forProgress: 1,
                hasTopGap: true,
                topGapWidth: width
            )
            let gapStart = StatusIconGeometry.visibleFraction(
                forProgress: 0.5,
                hasTopGap: true,
                topGapWidth: width
            )

            let half = StatusIconGeometry.splitFillProgress(
                forProgress: 0.5, hasTopGap: true, topGapWidth: width
            )
            XCTAssertEqual(
                StatusIconGeometry.visibleFraction(forProgress: half, hasTopGap: true, topGapWidth: width),
                gapStart,
                accuracy: 1e-9
            )

            let quarter = StatusIconGeometry.splitFillProgress(
                forProgress: 0.25, hasTopGap: true, topGapWidth: width
            )
            XCTAssertEqual(
                StatusIconGeometry.visibleFraction(forProgress: quarter, hasTopGap: true, topGapWidth: width),
                visibleArc * 0.25,
                accuracy: 1e-9
            )

            let threeQuarter = StatusIconGeometry.splitFillProgress(
                forProgress: 0.75, hasTopGap: true, topGapWidth: width
            )
            XCTAssertEqual(
                StatusIconGeometry.visibleFraction(
                    forProgress: threeQuarter, hasTopGap: true, topGapWidth: width
                ),
                visibleArc * 0.75,
                accuracy: 1e-9
            )

            XCTAssertEqual(
                StatusIconGeometry.splitFillProgress(
                    forProgress: 1, hasTopGap: true, topGapWidth: width
                ),
                1,
                accuracy: 1e-9
            )
        }
    }

    func testSplitFillProgressMatchesPlainProgressWithoutAGap() {
        for progress in [0.0, 0.37, 0.5, 1.0] {
            XCTAssertEqual(
                StatusIconGeometry.splitFillProgress(
                    forProgress: progress,
                    hasTopGap: false
                ),
                progress,
                accuracy: 1e-12
            )
        }
    }

    // MARK: - Three-digit value top gap

    /// A three-digit value like "100" is wider than two digits, so its top-gap
    /// arc must open further to keep the glyph ink clear of the arc ends. Narrow
    /// values keep the historical fixed width.
    func testValueTopGapWidensToClearThreeDigitInk() {
        let fixed = StatusIconGeometry.batteryValueTopGapWidth
        let radius: CGFloat = 51.5
        let clearance = StatusIconGeometry.batteryValueTopGapClearance

        // Two digits at the default scale stay on the fixed width.
        XCTAssertEqual(
            StatusIconGeometry.batteryValueGapWidth(clearingInkWidth: 42.53),
            fixed,
            accuracy: 1e-9
        )

        // Three digits ("100" ≈ 60 units of ink at the default 1.8 scale) open
        // the gap, and the arc ends then clear the ink by the declared amount.
        let threeDigitInk: CGFloat = 59.88
        let widened = StatusIconGeometry.batteryValueGapWidth(clearingInkWidth: threeDigitInk)
        XCTAssertGreaterThan(widened, fixed + 5)

        let halfGapAngle = widened / (2 * radius)
        let endOffsetX = radius * CGFloat(sin(Double(halfGapAngle)))
        XCTAssertGreaterThanOrEqual(
            endOffsetX,
            threeDigitInk / 2 + clearance - 1e-6
        )

        // Wider ink can never produce a narrower gap.
        XCTAssertGreaterThanOrEqual(
            StatusIconGeometry.batteryValueGapWidth(clearingInkWidth: 72.98),
            widened
        )
        // Non-finite or empty ink falls back to the fixed width.
        XCTAssertEqual(StatusIconGeometry.batteryValueGapWidth(clearingInkWidth: 0), fixed)
        XCTAssertEqual(StatusIconGeometry.batteryValueGapWidth(clearingInkWidth: .nan), fixed)
    }

    // MARK: - Rounded-square ring

    func testSharpSquareTrackUsesExactRightAngleCorners() {
        let track = StatusIconGeometry.batteryTrack(shape: .square)
        let points = pathPoints(track)
        let box = track.boundingBoxOfPath

        // The sharp outline is a polyline: the two bottom corners, the two top
        // corners, and the two ends of the narrow bottom notch.
        XCTAssertEqual(points.count, 6)
        XCTAssertEqual(box.minX, 8, accuracy: 0.01)
        XCTAssertEqual(box.maxX, 111, accuracy: 0.01)
        XCTAssertEqual(box.minY, 10, accuracy: 0.1)
        XCTAssertEqual(box.maxY, 113, accuracy: 0.1)
        XCTAssertTrue(StatusIconGeometry.canvas.contains(box))
        XCTAssertFalse(points.contains { $0.y < box.minY - 0.01 || $0.y > box.maxY + 0.01 })

        let start = StatusIconGeometry.batteryPoint(forProgress: 0, shape: .square)
        let end = StatusIconGeometry.batteryPoint(forProgress: 1, shape: .square)
        XCTAssertEqual(start.x, 19.5, accuracy: 0.01)
        XCTAssertEqual(end.x, 99.5, accuracy: 0.01)
        XCTAssertEqual(start.y, end.y, accuracy: 0.01)
        XCTAssertEqual(start.y, 113, accuracy: 0.1)

        // The top gap is cut out just like the rounded square's.
        let fill = StatusIconGeometry.batteryFill(
            progress: 0.5,
            hasTopGap: true,
            topGapWidth: 60,
            shape: .square
        )
        XCTAssertFalse(fill.isEmpty)
        for point in pathPoints(fill) where point.y < 11.5 {
            XCTAssertLessThanOrEqual(point.x, StatusIconGeometry.artworkCenterX - 30 + 0.5)
        }
    }

    func testRoundedSquareTrackKeepsTheArtworkFootprint() {
        let circle = StatusIconGeometry.batteryTrack().boundingBoxOfPath
        let square = StatusIconGeometry.batteryTrack(shape: .roundedSquare).boundingBoxOfPath

        XCTAssertFalse(square.isEmpty)
        XCTAssertTrue(StatusIconGeometry.canvas.contains(square))
        // The side and top extremes match the circle, so only the outline's
        // character changes; neither the menu-bar width nor the top alignment
        // moves when the user switches shapes.
        XCTAssertEqual(square.minX, circle.minX, accuracy: 0.5)
        XCTAssertEqual(square.maxX, circle.maxX, accuracy: 0.5)
        XCTAssertEqual(square.minY, circle.minY, accuracy: 0.5)
        XCTAssertEqual(square.midX, StatusIconGeometry.artworkCenterX, accuracy: 0.5)
        // The square's legs run down the sides instead of curving in toward the
        // bottom opening, so they end lower than the circle's arc ends.
        XCTAssertGreaterThan(square.maxY, circle.maxY + 10)
    }

    func testRoundedSquareMatchesTheSharpSquareHeight() {
        let rounded = StatusIconGeometry.batteryTrack(shape: .roundedSquare).boundingBoxOfPath
        let square = StatusIconGeometry.batteryTrack(shape: .square).boundingBoxOfPath

        // Switching between the two square shapes must not change the icon's
        // vertical footprint: the rounded outline keeps the same bottom edge
        // instead of being cut short by a wider bottom opening.
        XCTAssertEqual(rounded.minY, square.minY, accuracy: 0.1)
        XCTAssertEqual(rounded.maxY, square.maxY, accuracy: 0.1)
        XCTAssertEqual(rounded.height, square.height, accuracy: 0.1)
    }

    func testRoundedSquareProgressStartsAndEndsOnTheBottomOpeningEdges() {
        let start = StatusIconGeometry.batteryPoint(forProgress: 0, shape: .roundedSquare)
        let end = StatusIconGeometry.batteryPoint(forProgress: 1, shape: .roundedSquare)

        XCTAssertEqual(start.y, end.y, accuracy: 0.5)
        XCTAssertEqual(start.x + end.x, StatusIconGeometry.artworkCenterX * 2, accuracy: 0.5)
        XCTAssertLessThan(start.x, end.x)

        // The fill path ends exactly where the progress point reports, so the
        // charging bead and the fill share one endpoint.
        let points = pathPoints(StatusIconGeometry.batteryFill(progress: 0.3, shape: .roundedSquare))
        guard let last = points.last else {
            return XCTFail("a 30% square fill has no path points")
        }
        let point = StatusIconGeometry.batteryPoint(forProgress: 0.3, shape: .roundedSquare)
        XCTAssertEqual(last.x, point.x, accuracy: 0.01)
        XCTAssertEqual(last.y, point.y, accuracy: 0.01)
    }

    func testRoundedSquareValueGapIsLinearAndClearsTheInk() {
        let fixed = StatusIconGeometry.roundedSquareValueTopGapWidth
        XCTAssertEqual(StatusIconGeometry.batteryValueGapWidth(clearingInkWidth: 0, shape: .roundedSquare), fixed)
        XCTAssertEqual(StatusIconGeometry.batteryValueGapWidth(clearingInkWidth: 10, shape: .roundedSquare), fixed)

        let ink: CGFloat = 50
        let widened = StatusIconGeometry.batteryValueGapWidth(clearingInkWidth: ink, shape: .roundedSquare)
        XCTAssertEqual(widened, ink + StatusIconGeometry.batteryValueTopGapClearance * 2, accuracy: 0.001)
    }

    func testRoundedSquareFillSkipsTheTopGap() {
        let gapWidth: CGFloat = 60
        let radius = StatusIconGeometry.batteryValueGapWidth(clearingInkWidth: 48, shape: .roundedSquare)
        XCTAssertEqual(gapWidth, radius, accuracy: 0.001)

        let fill = StatusIconGeometry.batteryFill(
            progress: 0.5,
            hasTopGap: true,
            topGapWidth: gapWidth,
            shape: .roundedSquare
        )
        let gapStartX = StatusIconGeometry.artworkCenterX - gapWidth / 2
        for point in pathPoints(fill) where point.y < StatusIconGeometry.batteryTrack().boundingBox.minY + 2 {
            XCTAssertLessThanOrEqual(point.x, gapStartX + 0.5)
        }

        // Gapped and continuous fills of the same progress differ: the gapped
        // one stops at the opening edge, the continuous one runs through it.
        let continuous = StatusIconGeometry.batteryFill(progress: 0.5, shape: .roundedSquare)
        XCTAssertGreaterThan(continuous.boundingBoxOfPath.width, fill.boundingBoxOfPath.width)
    }

    func testRoundedSquareAirPodsHalvesStayOnTheirSide() {
        let left = StatusIconGeometry.airPodsArc(position: .left, progress: 0.8, shape: .roundedSquare)
        let right = StatusIconGeometry.airPodsArc(position: .right, progress: 0.8, shape: .roundedSquare)
        let leftBox = left.boundingBoxOfPath
        let rightBox = right.boundingBoxOfPath

        XCTAssertFalse(leftBox.isEmpty)
        XCTAssertFalse(rightBox.isEmpty)
        XCTAssertLessThanOrEqual(leftBox.maxX, StatusIconGeometry.artworkCenterX)
        XCTAssertGreaterThanOrEqual(rightBox.minX, StatusIconGeometry.artworkCenterX)
        XCTAssertEqual(leftBox.minY, rightBox.minY, accuracy: 0.01)
        XCTAssertTrue(StatusIconGeometry.canvas.contains(leftBox))
        XCTAssertTrue(StatusIconGeometry.canvas.contains(rightBox))
    }

    func testRoundedSquareVolumeFooterIsAStraightBar() {
        let track = StatusIconGeometry.volumeArcTrack(shape: .roundedSquare)
        let points = pathPoints(track)

        XCTAssertEqual(points.count, 2)
        guard points.count == 2 else { return }
        XCTAssertLessThan(points[0].x, points[1].x)
        XCTAssertEqual(points[0].y, points[1].y, accuracy: 0.001)
        XCTAssertTrue(StatusIconGeometry.canvas.contains(track.boundingBoxOfPath))

        // The bar is the chord of the circular arc: the same end x positions
        // keep the footer the same visual width in both outlines.
        let circle = StatusIconGeometry.volumeArcTrack()
        XCTAssertEqual(points[0].x, circle.boundingBoxOfPath.minX, accuracy: 0.01)
        XCTAssertGreaterThan(circle.boundingBoxOfPath.height, 4, "the circle footer stays an arc")

        let half = StatusIconGeometry.volumeArcFill(progress: 0.5, shape: .roundedSquare)
        guard let halfEnd = pathPoints(half).last else {
            return XCTFail("a half-filled square footer has no fill path")
        }
        XCTAssertEqual(halfEnd.x, (points[0].x + points[1].x) / 2, accuracy: 0.01)
        XCTAssertEqual(halfEnd.y, points[0].y, accuracy: 0.001)

        XCTAssertTrue(StatusIconGeometry.volumeArcFill(progress: 0, shape: .roundedSquare).isEmpty)
    }

    func testSquareVolumeBarSitsOnTheBottomEdge() {
        for shape in [IconRingShape.roundedSquare, .square] {
            for strokeScale in [1.0, 1.25, 2.0] as [CGFloat] {
                let track = StatusIconGeometry.volumeArcTrack(
                    shape: shape,
                    strokeScale: strokeScale
                )
                let bottom = track.boundingBoxOfPath.maxY + 7 * strokeScale / 2
                XCTAssertEqual(
                    bottom,
                    StatusIconGeometry.ringBottomEdgeY(strokeScale: strokeScale),
                    accuracy: 0.01,
                    "the straight volume bar's lower edge aligns with the ring bottom"
                )
            }
        }
    }

    func testRoundedSquareFooterDotsSitOnTheBottomEdge() {
        let centers = StatusIconGeometry.volumeFooterDotCenters(strokeScale: 1.25)
        let dots = StatusIconGeometry.volumeDots(shape: .roundedSquare)
        let bottom = StatusIconGeometry.ringBottomEdgeY(strokeScale: 1.25)
        let radius = StatusIconGeometry.volumeDotRadius * 2 * 1.125 / 2

        XCTAssertEqual(centers.count, 4)
        for (center, dot) in zip(centers, dots) {
            XCTAssertEqual(center.x, dot.x, accuracy: 0.001)
            XCTAssertEqual(center.y + radius, bottom, accuracy: 0.001,
                           "round dots sit on the ring's bottom edge")
        }
    }

    func testSharpSquareFooterPipsAreFlushSquaresOnTheBottomEdge() {
        let pips = StatusIconGeometry.volumeFooterPips(strokeScale: 1.25)
        XCTAssertEqual(pips.count, 4)
        let bottom = StatusIconGeometry.ringBottomEdgeY(strokeScale: 1.25)
        let dots = StatusIconGeometry.volumeDots(shape: .square)

        for (pip, dot) in zip(pips, dots) {
            XCTAssertEqual(pip.width, pip.height, accuracy: 0.001, "pips are square")
            XCTAssertEqual(pip.midX, dot.x, accuracy: 0.001)
            XCTAssertEqual(pip.maxY, bottom, accuracy: 0.001, "pips sit on the bottom edge")
            XCTAssertTrue(StatusIconGeometry.canvas.contains(pip))
        }
        // The pips line up with the bottom border's OUTER edge: their bottom
        // is below the square's geometric bottom by half the stroke width
        // (4 * scale).
        let track = StatusIconGeometry.batteryTrack(shape: .square)
        XCTAssertEqual(
            pips[0].maxY,
            track.boundingBoxOfPath.maxY + 4 * 1.25,
            accuracy: 0.001
        )
        XCTAssertEqual(pips[0].width, StatusIconGeometry.volumeDotRadius * 2 * 1.125, accuracy: 0.001)
    }

    func testRoundedSquareVolumeDotsSitOnOneLine() {
        let circle = StatusIconGeometry.volumeDots()
        let barY = StatusIconGeometry.volumeArcTrack(shape: .roundedSquare)
            .boundingBoxOfPath.midY
        for shape in [IconRingShape.roundedSquare, .square] {
            let square = StatusIconGeometry.volumeDots(shape: shape)
            XCTAssertEqual(square.map(\.x), circle.map(\.x))
            XCTAssertEqual(Set(square.map(\.y)).count, 1, "\(shape) dot row is horizontal")
            XCTAssertEqual(square[0].y, barY, accuracy: 0.01, "dots and the straight arc share a band")
        }
    }

    private func pathPoints(_ path: CGPath) -> [CGPoint] {
        var result: [CGPoint] = []
        path.applyWithBlock { element in
            let value = element.pointee
            switch value.type {
            case .moveToPoint, .addLineToPoint:
                result.append(value.points[0])
            case .addQuadCurveToPoint, .addCurveToPoint:
                result.append(value.points[value.type == .addQuadCurveToPoint ? 1 : 2])
            case .closeSubpath:
                break
            @unknown default:
                break
            }
        }
        return result
    }
}

private extension CGRect {
    func contains(_ other: CGRect) -> Bool {
        CGRectContainsRect(insetBy(dx: -0.01, dy: -0.01), other)
    }
}
