import Foundation
import XCTest
@testable import GlovebookCore

final class FuelCalculatorTests: XCTestCase {
    private func date(_ offsetDays: Double) -> Date {
        Date(timeIntervalSince1970: 1_700_000_000 + offsetDays * 86_400)
    }

    func testUSMPGAndWeightedAverageBeatArithmeticAverage() {
        let entries = [
            FuelFillEntry(date: date(0), odometer: 10_000, quantity: 10, isFull: true),
            // Short span: 100 mi / 2 gal = 50 MPG
            FuelFillEntry(date: date(5), odometer: 10_100, quantity: 2, isFull: true),
            // Long span: 300 mi / 12 gal = 25 MPG
            FuelFillEntry(date: date(12), odometer: 10_400, quantity: 12, isFull: true),
        ]
        let summary = FuelCalculator.calculate(entries: entries, unitSystem: .usMPG)
        XCTAssertNil(summary.results[0].efficiency)
        XCTAssertEqual(summary.results[1].efficiency ?? 0, 50.0, accuracy: 1e-6)
        XCTAssertEqual(summary.results[2].efficiency ?? 0, 25.0, accuracy: 1e-6)
        // Weighted total = 400 / 14 = 28.571429 (NOT arithmetic (50 + 25) / 2 = 37.5)
        XCTAssertEqual(summary.weightedAverage ?? 0, 400.0 / 14.0, accuracy: 1e-6)
    }

    func testMetricLitersPer100KmInverseFormula() {
        let entries = [
            FuelFillEntry(date: date(0), odometer: 50_000, quantity: 40, isFull: true),
            FuelFillEntry(date: date(7), odometer: 50_500, quantity: 35, isFull: true),
        ]
        let summary = FuelCalculator.calculate(entries: entries, unitSystem: .metricLPer100km)
        XCTAssertEqual(summary.results[1].efficiency ?? 0, 7.0, accuracy: 1e-6)
        XCTAssertEqual(summary.weightedAverage ?? 0, 7.0, accuracy: 1e-6)
    }

    func testConsecutivePartialFillsAccumulateWithoutSpikes() {
        let entries = [
            FuelFillEntry(date: date(0), odometer: 1_000, quantity: 10, isFull: true),
            FuelFillEntry(date: date(2), odometer: 1_100, quantity: 3, isFull: false),
            FuelFillEntry(date: date(4), odometer: 1_220, quantity: 4, isFull: false),
            FuelFillEntry(date: date(6), odometer: 1_300, quantity: 3, isFull: true),
        ]
        let summary = FuelCalculator.calculate(entries: entries, unitSystem: .usMPG)
        XCTAssertNil(summary.results[1].efficiency)
        XCTAssertNil(summary.results[2].efficiency)
        XCTAssertEqual(summary.results[3].efficiency ?? 0, 30.0, accuracy: 1e-6)
    }

    func testCombinedMissedAndPartialClearsBaseline() {
        let entries = [
            FuelFillEntry(date: date(0), odometer: 1_000, quantity: 10, isFull: true),
            FuelFillEntry(date: date(3), odometer: 1_200, quantity: 4, isFull: false, missedPrevious: true),
            // Next full fill sets a new baseline instead of computing against 1,000 or 1,200.
            FuelFillEntry(date: date(7), odometer: 1_400, quantity: 8, isFull: true),
            FuelFillEntry(date: date(11), odometer: 1_700, quantity: 10, isFull: true),
        ]
        let summary = FuelCalculator.calculate(entries: entries, unitSystem: .usMPG)
        XCTAssertEqual(summary.results[1].note, .missedBreak)
        XCTAssertNil(summary.results[1].efficiency)
        XCTAssertEqual(summary.results[2].note, .initialBaseline)
        XCTAssertNil(summary.results[2].efficiency)
        XCTAssertEqual(summary.results[3].efficiency ?? 0, 30.0, accuracy: 1e-6)
    }

    func testBackdatedInsertAndZeroDistanceAndRollback() {
        let entries = [
            FuelFillEntry(date: date(10), odometer: 1_300, quantity: 10, isFull: true),
            FuelFillEntry(date: date(0), odometer: 1_000, quantity: 10, isFull: true),
            FuelFillEntry(date: date(10), odometer: 1_300, quantity: 2, isFull: true, createdAt: date(10.1)),
            FuelFillEntry(date: date(15), odometer: 500, quantity: 9, isFull: true, rollbackApproved: true),
        ]
        let summary = FuelCalculator.calculate(entries: entries, unitSystem: .usMPG)
        XCTAssertEqual(summary.results[0].note, .initialBaseline)
        XCTAssertEqual(summary.results[1].efficiency ?? 0, 30.0, accuracy: 1e-6)
        XCTAssertEqual(summary.results[2].note, .zeroDistance)
        XCTAssertNil(summary.results[2].efficiency)
        XCTAssertEqual(summary.results[3].note, .odometerRollback)
        XCTAssertNil(summary.results[3].efficiency)
    }

    func testExactUnitConstantsAndHalfUpCurrencyRounding() {
        XCTAssertEqual(UnitConversions.kilometersPerMile, 1.609344, accuracy: 1e-12)
        XCTAssertEqual(UnitConversions.litersPerUSGallon, 3.785411784, accuracy: 1e-12)
        XCTAssertEqual(UnitConversions.litersPerImperialGallon, 4.54609, accuracy: 1e-12)
        XCTAssertEqual(UnitConversions.roundCurrencyHalfUp(Decimal(string: "1.005")!), Decimal(string: "1.01")!)
        XCTAssertEqual(UnitConversions.roundCurrencyHalfUp(Decimal(string: "1.004")!), Decimal(string: "1.00")!)
    }
}
