import XCTest
@testable import SyncMath

final class OffsetMathTests: XCTestCase {
    func testSampleIsClockMinusHeardPosition() {
        XCTAssertEqual(OffsetMath.sample(clockMs: 61_500, heardPositionSeconds: 61.0), 500, accuracy: 1e-9)
    }

    func testMedianOddAndEven() {
        XCTAssertEqual(OffsetMath.median([3, 1, 2]), 2)
        XCTAssertEqual(OffsetMath.median([4, 1, 2, 3]), 2.5)
        XCTAssertNil(OffsetMath.median([]))
    }

    func testOutliersAreDropped() {
        let samples: [Double] = [500, 520, 480, 510, 2500]
        XCTAssertEqual(OffsetMath.withoutOutliers(samples, windowMs: 400).sorted(), [480, 500, 510, 520])
    }

    func testOutlierFilterNeverEmptiesTheSet() {
        XCTAssertEqual(OffsetMath.withoutOutliers([0, 5000], windowMs: 10).count, 1)
        XCTAssertEqual(OffsetMath.withoutOutliers([], windowMs: 10), [])
    }

    func testEstimateMedianOfFiveRoundedTo10() {
        // median of the kept four (480, 500, 510, 520) = 505 → rounds to 510 (half away from zero)
        let out = OffsetMath.estimate(samples: [500, 520, 480, 510, 2500])
        XCTAssertEqual(out, .offset(510))
    }

    func testEstimateAppliesPerceptualLead() {
        let cfg = CalibrationConfig(perceptualLeadMs: 300)
        XCTAssertEqual(OffsetMath.estimate(samples: [700, 702, 698], config: cfg), .offset(400))
    }

    func testEstimateClampsSlightlyOutOfRange() {
        let cfg = CalibrationConfig(allowedRangeMs: -200...800, rejectMarginMs: 150)
        XCTAssertEqual(OffsetMath.estimate(samples: [900, 905, 895], config: cfg), .offset(800))
        XCTAssertEqual(OffsetMath.estimate(samples: [-300], config: cfg), .offset(-200))
    }

    func testEstimateRejectsFarOutOfRange() {
        let cfg = CalibrationConfig(allowedRangeMs: -200...800, rejectMarginMs: 150)
        XCTAssertEqual(OffsetMath.estimate(samples: [4000, 4010, 3990], config: cfg), .outOfRange(measuredMs: 4000))
    }

    func testEstimateWithNoSamples() {
        XCTAssertEqual(OffsetMath.estimate(samples: []), .noSamples)
    }

    func testRounding() {
        XCTAssertEqual(OffsetMath.round(504.9, toMultipleOf: 10), 500)
        XCTAssertEqual(OffsetMath.round(-505, toMultipleOf: 10), -510)
        XCTAssertEqual(OffsetMath.round(123.4, toMultipleOf: 0), 123.4)
    }

    func testFrequencySkew() {
        XCTAssertTrue(OffsetMath.isReliable(frequencySkew: 0.005))
        XCTAssertTrue(OffsetMath.isReliable(frequencySkew: -0.009))
        XCTAssertFalse(OffsetMath.isReliable(frequencySkew: 0.01))
        XCTAssertFalse(OffsetMath.isReliable(frequencySkew: -0.03))
    }

    func testTitlesMatch() {
        XCTAssertTrue(OffsetMath.titlesMatch(heard: "Paper Boats", playing: "paper boats (Remastered)"))
        XCTAssertTrue(OffsetMath.titlesMatch(heard: "Paper Boats - Live", playing: "Paper Boats"))
        XCTAssertFalse(OffsetMath.titlesMatch(heard: "Silver Street", playing: "Paper Boats"))
        XCTAssertTrue(OffsetMath.titlesMatch(heard: nil, playing: "Paper Boats"))
        XCTAssertTrue(OffsetMath.titlesMatch(heard: "Paper Boats", playing: nil))
    }
}
