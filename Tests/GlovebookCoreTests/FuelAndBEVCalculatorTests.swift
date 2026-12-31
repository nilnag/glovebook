import Foundation
import XCTest
@testable import GlovebookCore

private func day(_ offset: Double) -> Date {
    Date(timeIntervalSince1970: 1_700_000_000 + offset * 86_400)
}

private func dec(_ text: String) -> Decimal {
    Decimal(string: text)!
}

/// Property lists can carry `NaN`, infinity, and `Decimal.nan`, so they reach every decoding guard.
private func roundTrip<T: Codable>(_ value: T) throws -> T {
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    return try PropertyListDecoder().decode(T.self, from: encoder.encode(value))
}

private func assertRejected<T: Codable>(_ value: T, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertThrowsError(try roundTrip(value), label, file: file, line: line) { error in
        guard case DecodingError.dataCorrupted = error else {
            return XCTFail("\(label): unexpected error \(error)", file: file, line: line)
        }
    }
}

private func permutations<T>(_ items: [T]) -> [[T]] {
    guard items.count > 1 else { return [items] }
    return items.indices.flatMap { index -> [[T]] in
        var rest = items
        let item = rest.remove(at: index)
        return permutations(rest).map { [item] + $0 }
    }
}

// MARK: - Units and currency

final class UnitAndCurrencyTests: XCTestCase {
    func testDistanceAndVolumeRoundTrips() {
        for value in [0.0, 0.001, 1, 12.345, 9_999.9, 250_000] {
            XCTAssertEqual(UnitConversions.kilometersToMiles(UnitConversions.milesToKilometers(value)), value, accuracy: 1e-6)
            XCTAssertEqual(UnitConversions.litersToUSGallons(UnitConversions.usGallonsToLiters(value)), value, accuracy: 1e-6)
            XCTAssertEqual(UnitConversions.litersToImperialGallons(UnitConversions.imperialGallonsToLiters(value)), value, accuracy: 1e-6)
        }
        XCTAssertEqual(UnitConversions.imperialGallonsToLiters(1), 4.54609, accuracy: 1e-12)
    }

    func testEfficiencyConversions() throws {
        XCTAssertEqual(try XCTUnwrap(UnitConversions.usMPGToLitersPer100Km(30)), 7.840486, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(UnitConversions.usMPGToImperialMPG(30)), 36.028498, accuracy: 1e-6)
        for value in [0.5, 7.84, 30, 120] {
            let metric = try XCTUnwrap(UnitConversions.usMPGToLitersPer100Km(value))
            XCTAssertEqual(try XCTUnwrap(UnitConversions.litersPer100KmToUSMPG(metric)), value, accuracy: 1e-6)
            let imperial = try XCTUnwrap(UnitConversions.usMPGToImperialMPG(value))
            XCTAssertEqual(try XCTUnwrap(UnitConversions.imperialMPGToUSMPG(imperial)), value, accuracy: 1e-6)
        }
    }

    func testEfficiencyConversionsRejectBadInput() {
        let conversions = [
            UnitConversions.usMPGToLitersPer100Km, UnitConversions.litersPer100KmToUSMPG,
            UnitConversions.usMPGToImperialMPG, UnitConversions.imperialMPGToUSMPG,
        ]
        for convert in conversions {
            for value in [0, -1, Double.nan, .infinity, -.infinity] {
                XCTAssertNil(convert(value), "\(value)")
            }
        }
        XCTAssertNil(UnitConversions.usMPGToLitersPer100Km(.leastNonzeroMagnitude), "overflow must not become infinity")
    }

    func testUnitMetadata() {
        XCTAssertEqual(VehiclePowertrain.allCases, [.gasDiesel, .bev])
        XCTAssertEqual(DistanceUnit.allCases.map(\.symbol), ["mi", "km"])
        XCTAssertEqual(DistanceUnit.allCases.map(\.largeJumpThreshold), [2_000, 3_200])
        XCTAssertEqual(EnergyQuantityUnit.allCases.map(\.symbol), ["gal", "L", "imp gal", "kWh"])
    }

    func testUnitPresets() {
        let expected: [(UnitPreset, String, DistanceUnit, EnergyQuantityUnit, Bool, FuelUnitSystem?)] = [
            (.usMPG, "MPG", .miles, .usGallons, false, .usMPG),
            (.metricLPer100km, "L/100km", .kilometers, .liters, true, .metricLPer100km),
            (.metricKmPerLiter, "km/L", .kilometers, .liters, false, .metricKmPerLiter),
            (.ukImperialMPG, "Imp MPG", .miles, .liters, false, .ukImperialMPG),
            (.bevMiles, "mi/kWh", .miles, .kilowattHours, false, nil),
            (.bevKilometers, "kWh/100km", .kilometers, .kilowattHours, true, nil),
        ]
        XCTAssertEqual(expected.map(\.0), UnitPreset.allCases)
        for (preset, symbol, distance, quantity, per100, system) in expected {
            XCTAssertEqual(preset.efficiencyUnitSymbol, symbol)
            XCTAssertEqual(preset.distanceUnit, distance)
            XCTAssertEqual(preset.quantityUnit, quantity)
            XCTAssertEqual(preset.isConsumptionPer100, per100)
            XCTAssertEqual(preset.fuelUnitSystem, system)
            XCTAssertEqual(preset.isBEV, system == nil)
            if let system { XCTAssertEqual(system.isConsumptionPer100, per100) }
        }
        XCTAssertEqual(Set(UnitPreset.allCases.map(\.displayName)).count, UnitPreset.allCases.count)
        XCTAssertEqual(UnitPreset.ukImperialMPG.quantityInEfficiencyUnit(4.54609), 1.0, accuracy: 1e-6)
        XCTAssertEqual(UnitPreset.usMPG.quantityInEfficiencyUnit(10.0), 10.0, accuracy: 1e-9)
    }

    func testCurrencyMultiplicationAndDivision() {
        // 12.345 × 3.499 = 43.195155 exactly.
        XCTAssertEqual(UnitConversions.calculateTotalCost(quantity: dec("12.345"), unitPrice: dec("3.499")), dec("43.20"))
        // Exact half cent: 0.5 × 2.01 = 1.005. Half-to-even or binary math would give 1.00.
        XCTAssertEqual(UnitConversions.calculateTotalCost(quantity: dec("0.5"), unitPrice: dec("2.01")), dec("1.01"))
        XCTAssertEqual(UnitConversions.calculateTotalCost(quantity: 10, unitPrice: 0), 0)
        XCTAssertEqual(UnitConversions.calculateUnitPrice(totalCost: dec("43.20"), quantity: dec("12.345")), dec("3.50"))
        XCTAssertEqual(UnitConversions.calculateUnitPrice(totalCost: dec("43.195155"), quantity: dec("12.345"), scale: 3), dec("3.499"))
        XCTAssertEqual(UnitConversions.calculateUnitPrice(totalCost: 10, quantity: 3), dec("3.33"))
        XCTAssertEqual(UnitConversions.calculateUnitPrice(totalCost: 0, quantity: 3), 0)
        XCTAssertEqual(UnitConversions.calculateCostPerDistance(totalCost: 45, distance: 300), dec("0.15"))
    }

    func testCurrencyHelpersRejectBadInput() {
        XCTAssertNil(UnitConversions.calculateTotalCost(quantity: .nan, unitPrice: 1))
        XCTAssertNil(UnitConversions.calculateTotalCost(quantity: 1, unitPrice: .nan))
        XCTAssertNil(UnitConversions.calculateTotalCost(quantity: -1, unitPrice: 1))
        XCTAssertNil(UnitConversions.calculateTotalCost(quantity: 1, unitPrice: -1))
        XCTAssertNil(UnitConversions.calculateTotalCost(quantity: .greatestFiniteMagnitude, unitPrice: .greatestFiniteMagnitude))
        let divisions: [(Decimal, Decimal) -> Decimal?] = [
            { UnitConversions.calculateUnitPrice(totalCost: $0, quantity: $1) },
            { UnitConversions.calculateCostPerDistance(totalCost: $0, distance: $1) },
        ]
        for divide in divisions {
            XCTAssertNil(divide(1, 0))
            XCTAssertNil(divide(1, -1))
            XCTAssertNil(divide(1, .nan))
            XCTAssertNil(divide(.nan, 1))
            XCTAssertNil(divide(-1, 1))
        }
        XCTAssertTrue(UnitConversions.isFiniteNonNegative(0))
        XCTAssertTrue(UnitConversions.isFiniteNonNegative(dec("0.01")))
        XCTAssertFalse(UnitConversions.isFiniteNonNegative(dec("-0.01")))
        XCTAssertFalse(UnitConversions.isFiniteNonNegative(.nan))
    }

    func testCurrencyFormatting() {
        XCTAssertEqual(UnitConversions.formatCurrencyHalfUp(dec("1.005")), "$1.01")
        XCTAssertEqual(UnitConversions.formatCurrencyHalfUp(dec("1.004")), "$1.00")
        XCTAssertEqual(UnitConversions.formatCurrencyHalfUp(dec("1.015")), "$1.02")
        XCTAssertEqual(UnitConversions.formatCurrencyHalfUp(dec("1.025")), "$1.03")
        XCTAssertEqual(UnitConversions.formatCurrencyHalfUp(0), "$0.00")
        XCTAssertEqual(UnitConversions.formatCurrencyHalfUp(dec("1234567.5")), "$1,234,567.50")
        XCTAssertEqual(UnitConversions.formatCurrencyHalfUp(dec("-1.005")), "-$1.01")
        XCTAssertEqual(UnitConversions.formatCurrencyHalfUp(dec("9.99"), currencyCode: "GBP"), "£9.99")
        XCTAssertEqual(UnitConversions.formatCurrencyHalfUp(.nan), "—")
    }
}

// MARK: - Gas and diesel

final class FuelEngineTests: XCTestCase {
    private func fill(
        _ dayOffset: Double, _ odometer: Double, _ quantity: Double, cost: Decimal = 0,
        full: Bool = true, missed: Bool = false, rollback: Bool = false
    ) -> FuelFillEntry {
        FuelFillEntry(
            date: day(dayOffset), odometer: odometer, quantity: quantity, totalCost: cost,
            isFull: full, missedPrevious: missed, rollbackApproved: rollback
        )
    }

    private func notes(_ summary: FuelSummary) -> [FuelSpanNote?] {
        summary.results.map(\.note)
    }

    func testFullToFullInEveryUnitSystem() throws {
        let cases: [(FuelUnitSystem, Double, Double, Double)] = [
            (.usMPG, 300, 10, 30),
            (.metricLPer100km, 500, 35, 7),
            (.metricKmPerLiter, 500, 40, 12.5),
            (.ukImperialMPG, 400, UnitConversions.litersToImperialGallons(45.4609), 40),
        ]
        for (system, distance, quantity, expected) in cases {
            let summary = FuelCalculator.calculate(
                entries: [fill(0, 10_000, 20), fill(5, 10_000 + distance, quantity)], unitSystem: system
            )
            XCTAssertEqual(try XCTUnwrap(summary.results[1].efficiency), expected, accuracy: 1e-6, "\(system)")
            XCTAssertEqual(try XCTUnwrap(summary.weightedAverage), expected, accuracy: 1e-6, "\(system)")
            XCTAssertNil(summary.results[1].note)
        }
    }

    func testWeightedAverageDiffersFromArithmeticAverage() throws {
        let entries = [fill(0, 1_000, 10), fill(1, 1_100, 2), fill(2, 1_400, 12)]
        let mpg = FuelCalculator.calculate(entries: entries, unitSystem: .usMPG)
        XCTAssertEqual(try XCTUnwrap(mpg.weightedAverage), 400.0 / 14.0, accuracy: 1e-6)
        XCTAssertNotEqual(try XCTUnwrap(mpg.weightedAverage), (50.0 + 25.0) / 2, accuracy: 1)

        let metric = FuelCalculator.calculate(entries: entries, unitSystem: .metricLPer100km)
        XCTAssertEqual(try XCTUnwrap(metric.weightedAverage), 100.0 * 14.0 / 400.0, accuracy: 1e-6)
        XCTAssertNotEqual(try XCTUnwrap(metric.weightedAverage), (2.0 + 4.0) / 2, accuracy: 0.1)
    }

    func testSingleAndTriplePartialFills() throws {
        let single = FuelCalculator.calculate(
            entries: [fill(0, 1_000, 10), fill(1, 1_150, 4, full: false), fill(2, 1_300, 6)], unitSystem: .usMPG
        )
        XCTAssertEqual(notes(single), [.initialBaseline, .partialPending, nil])
        XCTAssertEqual(try XCTUnwrap(single.results[2].efficiency), 30, accuracy: 1e-6)

        let triple = FuelCalculator.calculate(entries: [
            fill(0, 1_000, 10), fill(1, 1_050, 2, full: false), fill(2, 1_100, 3, full: false),
            fill(3, 1_200, 1, full: false), fill(4, 1_300, 4), fill(5, 1_500, 10),
        ], unitSystem: .usMPG)
        XCTAssertEqual(notes(triple), [.initialBaseline, .partialPending, .partialPending, .partialPending, nil, nil])
        XCTAssertEqual(triple.results[4].spanQuantity, 10)
        XCTAssertEqual(try XCTUnwrap(triple.results[4].efficiency), 30, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(triple.results[5].efficiency), 20, accuracy: 1e-6, "partials must reset after closing")
    }

    func testFirstFill() throws {
        let full = FuelCalculator.calculate(entries: [fill(0, 1_000, 10)], unitSystem: .usMPG)
        XCTAssertEqual(notes(full), [.initialBaseline])
        XCTAssertNil(full.weightedAverage)

        let partial = FuelCalculator.calculate(
            entries: [fill(0, 1_000, 5, full: false), fill(1, 1_200, 8), fill(2, 1_500, 10)], unitSystem: .usMPG
        )
        XCTAssertEqual(notes(partial), [.partialPending, .initialBaseline, nil])
        XCTAssertEqual(try XCTUnwrap(partial.results[2].efficiency), 30, accuracy: 1e-6, "early partial must not leak in")

        let empty = FuelCalculator.calculate(entries: [], unitSystem: .usMPG)
        XCTAssertTrue(empty.results.isEmpty)
        XCTAssertNil(empty.weightedAverage)
    }

    func testZeroDistance() {
        let summary = FuelCalculator.calculate(entries: [fill(0, 1_000, 10), fill(1, 1_000, 2)], unitSystem: .metricLPer100km)
        XCTAssertEqual(notes(summary), [.initialBaseline, .zeroDistance])
        XCTAssertNil(summary.results[1].efficiency)
        XCTAssertNil(summary.weightedAverage)
    }

    func testBackdatedInsertRecomputesSpans() throws {
        let first = fill(0, 1_000, 10), last = fill(10, 1_600, 10), inserted = fill(5, 1_300, 15)
        let before = FuelCalculator.calculate(entries: [first, last], unitSystem: .usMPG)
        XCTAssertEqual(try XCTUnwrap(before.weightedAverage), 60, accuracy: 1e-6)

        let after = FuelCalculator.calculate(entries: [first, last, inserted], unitSystem: .usMPG)
        XCTAssertEqual(after.results.map(\.entryID), [first.id, inserted.id, last.id])
        XCTAssertEqual(try XCTUnwrap(after.results[1].efficiency), 20, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(after.results[2].efficiency), 30, accuracy: 1e-6)
        XCTAssertEqual(after, FuelCalculator.calculate(entries: [inserted, last, first], unitSystem: .usMPG))
    }

    func testMissedFull() throws {
        let summary = FuelCalculator.calculate(entries: [
            fill(0, 1_000, 10), fill(1, 1_100, 3, full: false), fill(2, 1_900, 10, missed: true), fill(3, 2_200, 10),
        ], unitSystem: .usMPG)
        XCTAssertEqual(notes(summary), [.initialBaseline, .partialPending, .missedBreak, nil])
        XCTAssertEqual(try XCTUnwrap(summary.results[3].efficiency), 30, accuracy: 1e-6)
        XCTAssertEqual(summary.totalValidDistance, 300)
    }

    func testMissedPartialClearsBaseline() throws {
        let summary = FuelCalculator.calculate(entries: [
            fill(0, 1_000, 10), fill(1, 1_200, 4, full: false, missed: true), fill(2, 1_300, 2, full: false),
            fill(3, 1_400, 8), fill(4, 1_700, 10),
        ], unitSystem: .usMPG)
        XCTAssertEqual(notes(summary), [.initialBaseline, .missedBreak, .partialPending, .initialBaseline, nil])
        XCTAssertEqual(try XCTUnwrap(summary.results[4].efficiency), 30, accuracy: 1e-6)
    }

    func testRollbackApprovedAndUnapproved() throws {
        func run(approved: Bool, full: Bool = true) -> FuelSummary {
            FuelCalculator.calculate(entries: [
                fill(0, 90_000, 10), fill(1, 90_100, 3, full: false),
                fill(2, 50, 10, full: full, rollback: approved), fill(3, 350, 10), fill(4, 750, 10),
            ], unitSystem: .usMPG)
        }
        let approved = run(approved: true)
        XCTAssertEqual(notes(approved), [.initialBaseline, .partialPending, .odometerRollback, nil, nil])
        XCTAssertEqual(try XCTUnwrap(approved.results[3].efficiency), 30, accuracy: 1e-6)

        for summary in [run(approved: false), run(approved: true, full: false)] {
            XCTAssertEqual(notes(summary), [.initialBaseline, .partialPending, .odometerRollback, .initialBaseline, nil])
            XCTAssertEqual(try XCTUnwrap(summary.results[4].efficiency), 40, accuracy: 1e-6)
        }
    }

    func testInvalidEntriesNeverReachTheMath() throws {
        let bad = [
            fill(1, -5, 10), fill(1, .nan, 10), fill(1, .infinity, 10), fill(1, 1_100, 0), fill(1, 1_100, -2),
            fill(1, 1_100, .nan), fill(1, 1_100, .infinity),
            FuelFillEntry(date: Date(timeIntervalSince1970: .nan), odometer: 1_100, quantity: 5),
        ]
        for entry in bad {
            let summary = FuelCalculator.calculate(entries: [fill(2, 1_300, 10), entry, fill(0, 1_000, 10)], unitSystem: .usMPG)
            XCTAssertEqual(summary.results.first { $0.entryID == entry.id }?.note, .invalidQuantity)
            XCTAssertEqual(try XCTUnwrap(summary.weightedAverage), 30, accuracy: 1e-6)
        }
        // A NaN odometer on the same date must not scramble the order of its valid neighbors.
        let sameDate = [fill(0, 1_300, 10), fill(0, .nan, 10), fill(0, 1_000, 10)]
        XCTAssertEqual(try XCTUnwrap(FuelCalculator.calculate(entries: sameDate, unitSystem: .usMPG).weightedAverage), 30, accuracy: 1e-6)
        // A tiny but legal quantity must not turn into infinity.
        let tiny = [fill(0, 0, 10), fill(1, 1_000, .leastNonzeroMagnitude)]
        XCTAssertNil(FuelCalculator.calculate(entries: tiny, unitSystem: .usMPG).results[1].efficiency)
    }

    func testValidateEntryHardErrors() {
        let cases: [(Double, Double, Decimal)] = [
            (-1, 10, 1), (.nan, 10, 1), (.infinity, 10, 1),
            (100, 0, 1), (100, -1, 1), (100, .nan, 1), (100, .infinity, 1),
            (100, 10, -1), (100, 10, .nan),
        ]
        for (odometer, quantity, cost) in cases {
            let result = FuelCalculator.validateEntry(
                odometer: odometer, quantity: quantity, totalCost: cost, previousOdometer: 50, distanceUnit: .miles
            )
            guard case .hardError(let message) = result else {
                XCTFail("\(odometer), \(quantity), \(cost): \(result)")
                continue
            }
            XCTAssertFalse(message.isEmpty)
        }
    }

    func testValidateEntrySoftWarnings() {
        func check(_ odometer: Double, after previous: Double?, _ unit: DistanceUnit) -> EntryValidationResult {
            FuelCalculator.validateEntry(odometer: odometer, quantity: 10, totalCost: 0, previousOdometer: previous, distanceUnit: unit)
        }
        XCTAssertEqual(check(100_000, after: nil, .miles), .valid)
        XCTAssertEqual(check(1_000, after: 1_000, .miles), .valid)
        XCTAssertEqual(check(3_000, after: 1_000, .miles), .valid)
        XCTAssertEqual(check(3_001, after: 1_000, .miles), .softWarning([.largeOdometerJump(delta: 2_001, threshold: 2_000)]))
        XCTAssertEqual(check(4_200, after: 1_000, .kilometers), .valid)
        XCTAssertEqual(check(4_201, after: 1_000, .kilometers), .softWarning([.largeOdometerJump(delta: 3_201, threshold: 3_200)]))
        XCTAssertEqual(check(999, after: 1_000, .miles), .softWarning([.odometerDecreased(previous: 1_000, current: 999)]))
        XCTAssertEqual(check(999, after: .nan, .miles), .valid)
    }

    func testCostSummary() {
        let summary = FuelCalculator.calculateCostSummary(entries: [
            fill(2, 1_300, 5, cost: dec("20.20")), fill(0, 1_000, 10, cost: dec("30.10")),
            fill(1, 1_100.5, 3, cost: dec("10.20"), full: false),
            fill(3, 1_400, 5, cost: .nan), fill(4, 1_500, 5, cost: -50),
        ])
        XCTAssertEqual(summary.totalSpend, dec("60.50"))
        XCTAssertEqual(summary.validDistance, 500, accuracy: 1e-9)
        // Baseline-only stop ($30.10) is excluded from measured cost/distance: ($10.20 + $20.20) / 500 = $0.0608 → $0.06.
        XCTAssertEqual(summary.costPerDistance, dec("0.06"))

        // Missed fill breaks the distance chain so unlogged miles never dilute costPerDistance.
        let withMissed = FuelCalculator.calculateCostSummary(entries: [
            fill(0, 1_000, 10, cost: 40),
            fill(1, 1_100, 5, cost: 20),
            fill(2, 2_100, 5, cost: 20, missed: true),
            fill(3, 2_200, 5, cost: 20),
        ])
        XCTAssertEqual(withMissed.totalSpend, 100)
        XCTAssertEqual(withMissed.validDistance, 200, accuracy: 1e-9)
        XCTAssertEqual(withMissed.costPerDistance, dec("0.20"))

        let single = FuelCalculator.calculateCostSummary(entries: [fill(0, 1_000, 10, cost: 30)])
        XCTAssertEqual(single, CostSummary(totalSpend: 30, validDistance: 0, costPerDistance: nil))
        XCTAssertEqual(
            FuelCalculator.calculateCostSummary(entries: []),
            CostSummary(totalSpend: 0, validDistance: 0, costPerDistance: nil)
        )
    }

    func testCostSummaryHalfCentAndRollbacks() {
        // 0.045 per mile exactly rounds up, not to even.
        let half = FuelCalculator.calculateCostSummary(entries: [fill(0, 0, 1), fill(1, 100, 1, cost: dec("4.5"))])
        XCTAssertEqual(half.costPerDistance, dec("0.05"))

        func distance(approved: Bool) -> Double {
            FuelCalculator.calculateCostSummary(entries: [
                fill(0, 10_000, 5), fill(1, 1_040, 5, rollback: approved), fill(2, 1_400, 5), fill(3, 1_700, 5),
            ]).validDistance
        }
        XCTAssertEqual(distance(approved: true), 660)
        XCTAssertEqual(distance(approved: false), 300)
    }

    func testCostSummaryRollbackWinsOverMissedFill() {
        // The row at 1,040 is both a rollback and a missed fill.
        func summary(approved: Bool, full: Bool = true) -> CostSummary {
            FuelCalculator.calculateCostSummary(entries: [
                fill(0, 10_000, 5, cost: 1), fill(1, 1_040, 5, cost: 2, full: full, missed: true, rollback: approved),
                fill(2, 10_400, 5, cost: 40), fill(3, 10_500, 5, cost: 20),
            ])
        }
        for broken in [summary(approved: false), summary(approved: true, full: false)] {
            XCTAssertEqual(broken, CostSummary(totalSpend: 63, validDistance: 100, costPerDistance: dec("0.20")))
        }
        XCTAssertEqual(summary(approved: true).validDistance, 9_460)
    }

    func testCostSummaryPartialFillNeverStartsAChain() {
        let expected = CostSummary(totalSpend: 61, validDistance: 100, costPerDistance: dec("0.20"))
        // First fill, after a missed fill, and after an approved rollback.
        let resets = [
            [fill(1, 1_000, 5, cost: 1, full: false)],
            [fill(0, 900, 5, cost: 1), fill(1, 1_000, 5, full: false, missed: true)],
            [fill(0, 9_000, 5, cost: 1), fill(1, 1_000, 5, full: false, rollback: true)],
        ]
        for reset in resets {
            let summary = FuelCalculator.calculateCostSummary(entries: reset + [
                fill(2, 1_050, 5, cost: 10, full: false), fill(3, 1_100, 5, cost: 30), fill(4, 1_200, 5, cost: 20),
            ])
            XCTAssertEqual(summary, expected)
        }
    }

    func testCostSummaryCountsSplitPurchasesOnlyAtMeasuredStops() {
        func stop(_ dayOffset: Double, _ odometer: Double, _ cost: Decimal, full: Bool, created: Double) -> FuelFillEntry {
            FuelFillEntry(
                date: day(dayOffset), odometer: odometer, quantity: 5, totalCost: cost, isFull: full, createdAt: day(created)
            )
        }
        // $10 partial, then $20 full, at one stop 100 miles on.
        let split = [stop(1, 1_100, 10, full: false, created: 1), stop(1, 1_100, 20, full: true, created: 1.1)]
        let measured = FuelCalculator.calculateCostSummary(entries: [fill(0, 1_000, 10, cost: 40)] + split)
        XCTAssertEqual(measured, CostSummary(totalSpend: 70, validDistance: 100, costPerDistance: dec("0.30")))

        // A split baseline stop is still baseline-only.
        let baseline = [stop(0, 1_000, 40, full: true, created: 0), stop(0, 1_000, 7, full: false, created: 0.1)]
        let excluded = FuelCalculator.calculateCostSummary(entries: baseline + split)
        XCTAssertEqual(excluded, CostSummary(totalSpend: 77, validDistance: 100, costPerDistance: dec("0.30")))

        // A second purchase at the stop where a missed fill or rollback broke the chain is excluded too.
        for (odometer, missed) in [(2_000.0, true), (50.0, false)] {
            let broken = FuelCalculator.calculateCostSummary(entries: [
                fill(0, 1_000, 10, cost: 40), fill(1, 1_100, 5, cost: 30),
                fill(2, odometer, 5, cost: 50, missed: missed, rollback: !missed), fill(3, odometer, 5, cost: 60),
            ])
            XCTAssertEqual(broken, CostSummary(totalSpend: 180, validDistance: 100, costPerDistance: dec("0.30")))
        }
    }

    func testCostSummaryLeavesOutRejectedRows() {
        let summary = FuelCalculator.calculateCostSummary(entries: [
            fill(0, 1_000, 10, cost: 40), fill(1, 1_050, 0, cost: 400), fill(2, 1_100, 5, cost: 20),
        ])
        XCTAssertEqual(summary, CostSummary(totalSpend: 60, validDistance: 100, costPerDistance: dec("0.20")))
    }

    func testCostSummaryHoldsTrailingPartialFillPendingUntilNextFullFill() {
        // Two closed full-fill spans at $0.12/mi ($36 / 300 mi each), followed by a $28 partial 100 mi later.
        // The trailing partial must NOT dilute or inflate validDistance or costPerDistance before a full fill closes it.
        let baseSpans = [
            fill(0, 1_000, 10, cost: dec("36.00")),
            fill(1, 1_300, 10, cost: dec("36.00")),
            fill(2, 1_600, 10, cost: dec("36.00")),
        ]
        let trailingPartial = baseSpans + [
            fill(3, 1_700, 7, cost: dec("28.00"), full: false),
        ]
        let summary = FuelCalculator.calculateCostSummary(entries: trailingPartial)
        XCTAssertEqual(summary.totalSpend, dec("136.00"))
        XCTAssertEqual(summary.validDistance, 600, accuracy: 1e-9)
        XCTAssertEqual(summary.costPerDistance, dec("0.12"))
        XCTAssertEqual(summary.exactCostPerDistance, dec("0.12"))

        // Adding a second trailing partial still holds both pending.
        let twoTrailingPartials = trailingPartial + [
            fill(4, 1_750, 4, cost: dec("14.00"), full: false),
        ]
        let stillPending = FuelCalculator.calculateCostSummary(entries: twoTrailingPartials)
        XCTAssertEqual(stillPending.totalSpend, dec("150.00"))
        XCTAssertEqual(stillPending.validDistance, 600, accuracy: 1e-9)
        XCTAssertEqual(stillPending.costPerDistance, dec("0.12"))
        XCTAssertEqual(stillPending.exactCostPerDistance, dec("0.12"))

        // Closing the span at mile 1,800 ($28 + $8 = $36 over 200 mi = $0.18/mi) flushes pending cost and distance:
        // ($36 + $36 + $36) / 800 = $108 / 800 = $0.135 exact -> $0.14 display.
        let closed = FuelCalculator.calculateCostSummary(
            entries: trailingPartial + [fill(4, 1_800, 3, cost: dec("8.00"), full: true)]
        )
        XCTAssertEqual(closed.totalSpend, dec("144.00"))
        XCTAssertEqual(closed.validDistance, 800, accuracy: 1e-9)
        XCTAssertEqual(closed.exactCostPerDistance, dec("0.135"))
        XCTAssertEqual(closed.costPerDistance, dec("0.14"))
    }

    func testCostSummaryDropsPendingPartialOnMissedFillAndOdometerRollback() {
        // 1. Partial-then-missed (full missed break): pending $28 and 100 mi before the break are dropped.
        let missedFull = FuelCalculator.calculateCostSummary(entries: [
            fill(0, 1_000, 10, cost: dec("36.00")),
            fill(1, 1_300, 10, cost: dec("36.00")),
            fill(2, 1_400, 7, cost: dec("28.00"), full: false),
            fill(3, 2_000, 10, cost: dec("40.00"), full: true, missed: true),
            fill(4, 2_300, 10, cost: dec("36.00"), full: true),
        ])
        XCTAssertEqual(missedFull.totalSpend, dec("176.00"))
        XCTAssertEqual(missedFull.validDistance, 600, accuracy: 1e-9)
        XCTAssertEqual(missedFull.costPerDistance, dec("0.12"))
        XCTAssertEqual(missedFull.exactCostPerDistance, dec("0.12"))

        // 2. Partial-then-missed (partial missed break): clears baseline until the next full fill.
        let missedPartial = FuelCalculator.calculateCostSummary(entries: [
            fill(0, 1_000, 10, cost: dec("36.00")),
            fill(1, 1_300, 10, cost: dec("36.00")),
            fill(2, 1_400, 7, cost: dec("28.00"), full: false),
            fill(3, 2_000, 5, cost: dec("20.00"), full: false, missed: true),
            fill(4, 2_100, 9, cost: dec("30.00"), full: true),
            fill(5, 2_400, 10, cost: dec("36.00"), full: true),
        ])
        XCTAssertEqual(missedPartial.totalSpend, dec("186.00"))
        XCTAssertEqual(missedPartial.validDistance, 600, accuracy: 1e-9)
        XCTAssertEqual(missedPartial.costPerDistance, dec("0.12"))
        XCTAssertEqual(missedPartial.exactCostPerDistance, dec("0.12"))

        // 3. Partial-then-rollback (approved full, unapproved full, and approved partial).
        let approvedFullRollback = FuelCalculator.calculateCostSummary(entries: [
            fill(0, 10_000, 10, cost: dec("36.00")),
            fill(1, 10_300, 10, cost: dec("36.00")),
            fill(2, 10_400, 7, cost: dec("28.00"), full: false),
            fill(3, 100, 10, cost: dec("35.00"), full: true, rollback: true),
            fill(4, 400, 10, cost: dec("36.00"), full: true),
        ])
        XCTAssertEqual(approvedFullRollback.totalSpend, dec("171.00"))
        XCTAssertEqual(approvedFullRollback.validDistance, 600, accuracy: 1e-9)
        XCTAssertEqual(approvedFullRollback.costPerDistance, dec("0.12"))
        XCTAssertEqual(approvedFullRollback.exactCostPerDistance, dec("0.12"))

        for (approved, full) in [(false, true), (true, false)] {
            let rollback = FuelCalculator.calculateCostSummary(entries: [
                fill(0, 10_000, 10, cost: dec("36.00")),
                fill(1, 10_300, 10, cost: dec("36.00")),
                fill(2, 10_400, 7, cost: dec("28.00"), full: false),
                fill(3, 100, 6, cost: dec("20.00"), full: full, rollback: approved),
                fill(4, 200, 9, cost: dec("30.00"), full: true),
                fill(5, 500, 10, cost: dec("36.00"), full: true),
            ])
            XCTAssertEqual(rollback.totalSpend, dec("186.00"))
            XCTAssertEqual(rollback.validDistance, 600, accuracy: 1e-9)
            XCTAssertEqual(rollback.costPerDistance, dec("0.12"))
            XCTAssertEqual(rollback.exactCostPerDistance, dec("0.12"))
        }
    }

    func testCostSummaryZeroDistancePartialAndFullStops() {
        func stop(_ dayOffset: Double, _ odometer: Double, _ cost: Decimal, full: Bool, created: Double) -> FuelFillEntry {
            FuelFillEntry(
                date: day(dayOffset), odometer: odometer, quantity: 5, totalCost: cost, isFull: full, createdAt: day(created)
            )
        }

        // Trailing zero-distance partial after a closed span stays pending until a full fill closes it.
        let closedPlusZeroPartial = [
            stop(0, 1_000, 40, full: true, created: 0),
            stop(1, 1_100, 20, full: true, created: 1),
            stop(1, 1_100, 15, full: false, created: 1.1),
        ]
        let pendingZero = FuelCalculator.calculateCostSummary(entries: closedPlusZeroPartial)
        XCTAssertEqual(pendingZero.totalSpend, 75)
        XCTAssertEqual(pendingZero.validDistance, 100, accuracy: 1e-9)
        XCTAssertEqual(pendingZero.costPerDistance, dec("0.20"))
        XCTAssertEqual(pendingZero.exactCostPerDistance, dec("0.20"))

        // Closing that zero-distance partial with a same-odometer full fill attributes both to the 100-mile span.
        let closedAtSameStop = FuelCalculator.calculateCostSummary(
            entries: closedPlusZeroPartial + [stop(1, 1_100, 5, full: true, created: 1.2)]
        )
        XCTAssertEqual(closedAtSameStop.totalSpend, 80)
        XCTAssertEqual(closedAtSameStop.validDistance, 100, accuracy: 1e-9)
        XCTAssertEqual(closedAtSameStop.costPerDistance, dec("0.40"))
        XCTAssertEqual(closedAtSameStop.exactCostPerDistance, dec("0.40"))

        // Multiple zero-distance partials at an intermediate stop accumulate cleanly into the closing full fill.
        let intermediateZeroPartials = FuelCalculator.calculateCostSummary(entries: [
            stop(0, 1_000, 40, full: true, created: 0),
            stop(1, 1_050, 10, full: false, created: 1),
            stop(1, 1_050, 8, full: false, created: 1.1),
            stop(2, 1_100, 12, full: true, created: 2),
        ])
        XCTAssertEqual(intermediateZeroPartials.totalSpend, 70)
        XCTAssertEqual(intermediateZeroPartials.validDistance, 100, accuracy: 1e-9)
        XCTAssertEqual(intermediateZeroPartials.costPerDistance, dec("0.30"))
        XCTAssertEqual(intermediateZeroPartials.exactCostPerDistance, dec("0.30"))

        // Zero-distance partial + zero-distance full at an unmeasured baseline remain baseline-only.
        let baselineZeroSplit = FuelCalculator.calculateCostSummary(entries: [
            stop(0, 1_000, 40, full: true, created: 0),
            stop(0, 1_000, 7, full: false, created: 0.1),
            stop(0, 1_000, 5, full: true, created: 0.2),
            stop(1, 1_100, 20, full: true, created: 1),
        ])
        XCTAssertEqual(baselineZeroSplit.totalSpend, 72)
        XCTAssertEqual(baselineZeroSplit.validDistance, 100, accuracy: 1e-9)
        XCTAssertEqual(baselineZeroSplit.costPerDistance, dec("0.20"))
        XCTAssertEqual(baselineZeroSplit.exactCostPerDistance, dec("0.20"))
    }

    func testFullyTiedFillsIgnoreInputOrder() {
        let tied = [(2.0, 10, false), (5.0, 20, true), (3.0, 30, false)].map { quantity, cost, full in
            FuelFillEntry(date: day(1), odometer: 1_100, quantity: quantity, totalCost: Decimal(cost), isFull: full)
        }
        let entries = [fill(0, 1_000, 10, cost: 40)] + tied + [fill(2, 1_300, 8, cost: 25)]
        let expected = FuelCalculator.calculate(entries: entries, unitSystem: .usMPG)
        XCTAssertEqual(
            expected.results[1...3].map(\.entryID.uuidString), tied.map(\.id.uuidString).sorted(), "id breaks the tie"
        )
        let cost = FuelCalculator.calculateCostSummary(entries: entries)
        for shuffled in permutations(entries) {
            XCTAssertEqual(FuelCalculator.calculate(entries: shuffled, unitSystem: .usMPG), expected)
            XCTAssertEqual(FuelCalculator.calculateCostSummary(entries: shuffled), cost)
        }
    }

    func testFuelEntryCodable() throws {
        let entry = FuelFillEntry(
            date: day(1), odometer: 1_234.5, quantity: 9.87, totalCost: dec("34.56"),
            isFull: false, missedPrevious: true, rollbackApproved: true, createdAt: day(2)
        )
        XCTAssertEqual(try roundTrip(entry), entry)
        XCTAssertEqual(try JSONDecoder().decode(FuelFillEntry.self, from: JSONEncoder().encode(entry)), entry)

        assertRejected(fill(0, .nan, 1), "NaN odometer")
        assertRejected(fill(0, 1, .infinity), "infinite quantity")
        assertRejected(fill(0, 1, 1, cost: .nan), "NaN cost")
        assertRejected(FuelFillEntry(date: Date(timeIntervalSince1970: .nan), odometer: 1, quantity: 1, createdAt: day(0)), "NaN date")
        assertRejected(FuelFillEntry(date: day(0), odometer: 1, quantity: 1, createdAt: Date(timeIntervalSince1970: .infinity)), "infinite createdAt")
    }
}

// MARK: - Battery electric

final class BEVCalculatorTests: XCTestCase {
    private func charge(
        _ dayOffset: Double, _ odometer: Double, _ kWh: Double, cost: Decimal = 0,
        start: Double? = nil, end: Double? = nil, missed: Bool = false, rollback: Bool = false
    ) -> BEVChargeSession {
        BEVChargeSession(
            date: day(dayOffset), odometer: odometer, kWhAdded: kWh, totalCost: cost,
            startSoCPercent: start, endSoCPercent: end, missedPrevious: missed, rollbackApproved: rollback
        )
    }

    private func notes(_ summary: BEVSummary) -> [BEVSessionNote] {
        summary.results.map(\.note)
    }

    func testMatchedSoCIsExact() throws {
        let summary = BEVCalculator.calculate(sessions: [
            charge(1, 1_200, 50, cost: dec("10.00"), end: 82), charge(0, 1_000, 60, cost: dec("14.00"), end: 80),
        ])
        XCTAssertEqual(notes(summary), [.initialBaseline, .matchedSoCSpan])
        XCTAssertEqual(summary.results[1].efficiencyKind, .exactMatchedSoC)
        XCTAssertEqual(try XCTUnwrap(summary.results[1].efficiency), 4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(summary.exactEfficiency), 4, accuracy: 1e-9)
        XCTAssertEqual(summary.efficiencyKind, .exactMatchedSoC)
        XCTAssertEqual(summary.exactMatchedDistance, 200)
        XCTAssertEqual(summary.exactMatchedKWh, 50, accuracy: 1e-9)
        XCTAssertEqual(summary.totalKWh, 110)
        XCTAssertEqual(summary.totalChargingCost, 24)
        // Initial baseline ($14.00 at mile 1,000) covers unmeasured travel; only $10.00 / 200 mi = $0.05 counts.
        XCTAssertEqual(summary.costPerDistance, dec("0.05"))
        XCTAssertEqual(summary.exactCostPerDistance, dec("0.05"))
    }

    func testSoCToleranceBoundary() {
        func lastNote(_ end: Double, tolerance: Double = 2) -> BEVSessionNote? {
            BEVCalculator.calculate(
                sessions: [charge(0, 1_000, 10, end: 80.1), charge(1, 1_100, 25, end: end)], socMatchTolerancePercent: tolerance
            ).results.last?.note
        }
        XCTAssertEqual(lastNote(82.1), .matchedSoCSpan)
        XCTAssertEqual(lastNote(78.1), .matchedSoCSpan)
        XCTAssertEqual(lastNote(82.2), .openRollingOnly)
        XCTAssertEqual(lastNote(78.0), .openRollingOnly)
        XCTAssertEqual(lastNote(85, tolerance: 5), .matchedSoCSpan)
    }

    func testIntermediateSessionsCountTowardMatchedSpan() throws {
        let summary = BEVCalculator.calculate(sessions: [
            charge(0, 1_000, 40, end: 80), charge(1, 1_100, 10, end: 60), charge(2, 1_150, 5),
            charge(3, 1_150, 5, end: 50), charge(4, 1_400, 80, end: 81), charge(5, 1_500, 20, end: 80),
        ])
        XCTAssertEqual(
            notes(summary),
            [.initialBaseline, .openRollingOnly, .openRollingOnly, .zeroDistance, .matchedSoCSpan, .matchedSoCSpan]
        )
        XCTAssertEqual(summary.results[4].deltaDistance, 400)
        XCTAssertEqual(try XCTUnwrap(summary.results[4].efficiency), 4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(summary.results[5].efficiency), 5, accuracy: 1e-9)
        XCTAssertEqual(summary.exactMatchedDistance, 500)
        XCTAssertEqual(summary.exactMatchedKWh, 120, accuracy: 1e-9)
    }

    func testUnusualFirstChargeDoesNotBlockLaterMatches() throws {
        let summary = BEVCalculator.calculate(sessions: [
            charge(0, 1_000, 60, end: 100), charge(1, 1_100, 10, end: 80), charge(2, 1_300, 50, end: 80),
        ])
        XCTAssertEqual(notes(summary), [.initialBaseline, .openRollingOnly, .matchedSoCSpan])
        XCTAssertEqual(try XCTUnwrap(summary.exactEfficiency), 4, accuracy: 1e-9)
        XCTAssertEqual(summary.exactMatchedDistance, 200)
        XCTAssertEqual(try XCTUnwrap(summary.approximateEfficiency), 5, accuracy: 1e-9)
    }

    func testUnmatchedSessionsAreApproximate() throws {
        let summary = BEVCalculator.calculate(sessions: [
            charge(0, 1_000, 60, end: 90), charge(1, 1_100, 20, end: 60), charge(2, 1_300, 60),
        ])
        XCTAssertEqual(notes(summary), [.initialBaseline, .openRollingOnly, .openRollingOnly])
        XCTAssertEqual(summary.results[1].efficiencyKind, .approximateRolling)
        XCTAssertNil(summary.exactEfficiency)
        XCTAssertEqual(summary.exactMatchedKWh, 0)
        // 300 mi / 80 kWh; the first session's energy came before this distance.
        XCTAssertEqual(try XCTUnwrap(summary.approximateEfficiency), 3.75, accuracy: 1e-9)
        XCTAssertEqual(summary.efficiencyKind, .approximateRolling)
    }

    func testKilowattHoursPer100Km() throws {
        let summary = BEVCalculator.calculate(
            sessions: [charge(0, 1_000, 30, end: 80), charge(1, 1_300, 54, cost: 27, end: 80)],
            distanceUnit: .kilometers, consumptionPer100: true
        )
        XCTAssertEqual(try XCTUnwrap(summary.exactEfficiency), 18, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(summary.approximateEfficiency), 18, accuracy: 1e-9)
        XCTAssertEqual(summary.costPerDistance, dec("0.09"))
    }

    func testFreeCharging() {
        let free = BEVCalculator.calculate(sessions: [charge(0, 1_000, 30), charge(1, 1_100, 25)])
        XCTAssertEqual(free.totalChargingCost, 0)
        XCTAssertEqual(free.costPerDistance, 0)
        XCTAssertEqual(free.efficiencyKind, .approximateRolling)
    }

    func testNoValidSpan() {
        let atOneStop = [charge(0, 1_000, 30, end: 80), charge(1, 1_000, 5, end: 80)]
        for sessions in [[], [atOneStop[0]], atOneStop] {
            let summary = BEVCalculator.calculate(sessions: sessions)
            XCTAssertNil(summary.exactEfficiency)
            XCTAssertNil(summary.approximateEfficiency)
            XCTAssertNil(summary.efficiencyKind)
            XCTAssertNil(summary.costPerDistance)
        }
        XCTAssertEqual(notes(BEVCalculator.calculate(sessions: atOneStop)), [.initialBaseline, .zeroDistance])
    }

    func testRollbackResetsMatching() throws {
        func run(approved: Bool) -> BEVSummary {
            BEVCalculator.calculate(sessions: [
                charge(0, 50_000, 30, end: 80), charge(1, 10, 20, end: 80, rollback: approved),
                charge(2, 210, 50, end: 80), charge(3, 310, 20, end: 80),
            ])
        }
        let approved = run(approved: true)
        XCTAssertEqual(notes(approved), [.initialBaseline, .odometerRollback, .matchedSoCSpan, .matchedSoCSpan])
        XCTAssertEqual(approved.totalValidDistance, 300)
        XCTAssertEqual(approved.exactMatchedKWh, 70, accuracy: 1e-9)

        let unapproved = run(approved: false)
        XCTAssertEqual(notes(unapproved), [.initialBaseline, .odometerRollback, .initialBaseline, .matchedSoCSpan])
        XCTAssertEqual(unapproved.totalValidDistance, 100)
        XCTAssertEqual(try XCTUnwrap(unapproved.exactEfficiency), 5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(unapproved.approximateEfficiency), 5, accuracy: 1e-9)
    }

    func testInvalidSessionsAreRejectedAndBreakExactSpans() {
        let bad = [
            charge(1, 1_100, 0), charge(1, 1_100, -1), charge(1, 1_100, .nan), charge(1, 1_100, .infinity),
            charge(1, -1, 10), charge(1, .nan, 10), charge(1, 1_100, 10, cost: -1), charge(1, 1_100, 10, cost: .nan),
            charge(1, 1_100, 10, start: -0.1), charge(1, 1_100, 10, end: 100.1), charge(1, 1_100, 10, end: .nan),
        ]
        for session in bad {
            let summary = BEVCalculator.calculate(sessions: [
                charge(0, 1_000, 30, cost: 5, end: 80), session, charge(2, 1_200, 50, cost: 5, end: 80),
            ])
            XCTAssertEqual(notes(summary), [.initialBaseline, .invalidInput, .openRollingOnly], "\(session)")
            XCTAssertNil(summary.exactEfficiency, "energy across an invalid session is unknown")
            XCTAssertEqual(summary.totalChargingCost, 10)
            XCTAssertEqual(summary.totalKWh, 80)
        }
    }

    func testSecondSessionAtAStopClosesExactSpan() throws {
        let sessions = [charge(0, 0, 30, end: 80), charge(1, 100, 20, end: 60), charge(2, 100, 5, end: 80)]
        let summary = BEVCalculator.calculate(sessions: sessions)
        XCTAssertEqual(notes(summary), [.initialBaseline, .openRollingOnly, .matchedSoCSpan])
        XCTAssertEqual(summary.results[2].efficiencyKind, .exactMatchedSoC)
        XCTAssertEqual(summary.results[2].deltaDistance, 100)
        XCTAssertEqual(try XCTUnwrap(summary.results[2].efficiency), 4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(summary.exactEfficiency), 4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(summary.approximateEfficiency), 4, accuracy: 1e-9)
        XCTAssertEqual(summary.exactMatchedDistance, 100)
        XCTAssertEqual(summary.exactMatchedKWh, 25, accuracy: 1e-9)

        // The closed span's anchors are gone: 60% at mile 200 must not match 60% at mile 100 and overlap it.
        let longer = BEVCalculator.calculate(sessions: sessions + [
            charge(3, 100, 1, end: 81), charge(4, 200, 10, end: 60), charge(5, 200, 9, end: 80),
        ])
        XCTAssertEqual(
            notes(longer).suffix(3), [.zeroDistance, .openRollingOnly, .matchedSoCSpan], "one stop alone never matches"
        )
        XCTAssertEqual(longer.exactMatchedDistance, 200)
        XCTAssertEqual(longer.exactMatchedDistance, longer.totalValidDistance)
        XCTAssertEqual(longer.exactMatchedKWh, 45, accuracy: 1e-9)
    }

    func testFullyTiedSessionsIgnoreInputOrder() {
        let tied = [(20.0, 60.0), (5.0, 80.0), (7.0, 70.0)].map { kWh, end in
            BEVChargeSession(date: day(1), odometer: 1_100, kWhAdded: kWh, endSoCPercent: end)
        }
        let sessions = [charge(0, 1_000, 30, end: 80)] + tied + [charge(2, 1_300, 40, end: 70)]
        let expected = BEVCalculator.calculate(sessions: sessions)
        XCTAssertEqual(expected.results[1...3].map(\.sessionID.uuidString), tied.map(\.id.uuidString).sorted())
        for shuffled in permutations(sessions) {
            XCTAssertEqual(BEVCalculator.calculate(sessions: shuffled), expected)
        }
    }

    func testChargeSessionCodable() throws {
        let session = charge(1, 1_234.5, 45.6, cost: dec("12.34"), start: 0, end: 100, rollback: true)
        XCTAssertEqual(try roundTrip(session), session)
        XCTAssertEqual(try JSONDecoder().decode(BEVChargeSession.self, from: JSONEncoder().encode(session)), session)
        let withoutSoC = charge(1, 1, 1)
        XCTAssertEqual(try roundTrip(withoutSoC), withoutSoC)

        assertRejected(charge(0, .infinity, 1), "infinite odometer")
        assertRejected(charge(0, 1, .nan), "NaN kWh")
        assertRejected(charge(0, 1, 1, cost: .nan), "NaN cost")
        assertRejected(charge(0, 1, 1, start: .nan), "NaN start SoC")
        assertRejected(charge(0, 1, 1, end: 101), "end SoC above 100")
        assertRejected(BEVChargeSession(date: Date(timeIntervalSince1970: .nan), odometer: 1, kWhAdded: 1, createdAt: day(0)), "NaN date")
        assertRejected(BEVChargeSession(date: day(0), odometer: 1, kWhAdded: 1, createdAt: Date(timeIntervalSince1970: .nan)), "NaN createdAt")
    }

    func testInvalidJSONIsRejected() throws {
        let valid = try JSONEncoder().encode(charge(0, 1_000, 30, end: 80))
        let text = try XCTUnwrap(String(data: valid, encoding: .utf8))
        XCTAssertTrue(text.contains("\"endSoCPercent\":80"))
        let outOfRange = text.replacingOccurrences(of: "\"endSoCPercent\":80", with: "\"endSoCPercent\":-5")
        for json in [outOfRange, "{}", "{\"id\":\"nope\"}", "[", ""] {
            XCTAssertThrowsError(try JSONDecoder().decode(BEVChargeSession.self, from: Data(json.utf8)), json)
        }
    }

    func testMissedPreviousClearsPriorAnchorsAndStartsFreshSpan() throws {
        let summary = BEVCalculator.calculate(sessions: [
            charge(0, 1_000, 40, cost: dec("12.00"), end: 80),
            charge(1, 1_200, 50, cost: dec("15.00"), end: 80),
            // 1,300 miles driven with unlogged fast charges; clears 80% anchor and seeds 60% anchor at 2,500.
            charge(5, 2_500, 45, cost: dec("20.00"), end: 60, missed: true),
            // Must NOT match the pre-break 80% anchor from mile 1,200.
            charge(6, 2_600, 25, cost: dec("10.00"), end: 80),
            // Matches the post-break 60% anchor at mile 2,500 (within ±2%).
            charge(7, 2_800, 55, cost: dec("12.00"), end: 61),
        ])
        XCTAssertEqual(
            notes(summary),
            [.initialBaseline, .matchedSoCSpan, .missedBreak, .openRollingOnly, .matchedSoCSpan]
        )
        XCTAssertNil(summary.results[2].efficiency)
        XCTAssertNil(summary.results[2].deltaDistance)
        XCTAssertEqual(summary.results[3].efficiencyKind, .approximateRolling)
        XCTAssertEqual(summary.results[3].deltaDistance, 100)
        XCTAssertEqual(try XCTUnwrap(summary.results[3].efficiency), 4, accuracy: 1e-9)
        XCTAssertEqual(summary.results[4].efficiencyKind, .exactMatchedSoC)
        XCTAssertEqual(summary.results[4].deltaDistance, 300)
        XCTAssertEqual(try XCTUnwrap(summary.results[4].efficiency), 3.75, accuracy: 1e-9)

        XCTAssertEqual(summary.totalValidDistance, 500)
        XCTAssertEqual(summary.exactMatchedDistance, 500)
        XCTAssertEqual(summary.exactMatchedKWh, 130, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(summary.exactEfficiency), 500.0 / 130.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(summary.approximateEfficiency), 500.0 / 130.0, accuracy: 1e-9)
        XCTAssertEqual(summary.totalKWh, 215, accuracy: 1e-9)
        XCTAssertEqual(summary.totalChargingCost, 69)
        // Initial baseline ($12) and missed-charge break ($20) are both excluded from measured distance cost:
        // ($15 + $10 + $12) / 500 = $0.074 -> $0.07 display, $0.074 exact.
        XCTAssertEqual(summary.costPerDistance, dec("0.07"))
        XCTAssertEqual(summary.exactCostPerDistance, dec("0.074"))
    }

    func testMissedPreviousWithoutSoCAndRollbackPrecedenceAndLegacyJSON() throws {
        let rolling = BEVCalculator.calculate(sessions: [
            charge(0, 1_000, 30),
            charge(1, 1_120, 30),
            charge(2, 2_000, 50, missed: true),
            charge(3, 2_150, 30),
        ])
        XCTAssertEqual(notes(rolling), [.initialBaseline, .openRollingOnly, .missedBreak, .openRollingOnly])
        XCTAssertEqual(rolling.totalValidDistance, 270)
        XCTAssertEqual(try XCTUnwrap(rolling.approximateEfficiency), 4.5, accuracy: 1e-9)

        // Odometer rollback takes precedence when both rollback and missedPrevious are set.
        let unapprovedRollback = BEVCalculator.calculate(sessions: [
            charge(0, 10_000, 30, end: 80),
            charge(1, 100, 25, end: 80, missed: true, rollback: false),
            charge(2, 300, 40, end: 80),
            charge(3, 500, 50, end: 80),
        ])
        XCTAssertEqual(notes(unapprovedRollback), [.initialBaseline, .odometerRollback, .initialBaseline, .matchedSoCSpan])
        XCTAssertEqual(unapprovedRollback.totalValidDistance, 200)

        // Legacy JSON encoded before `missedPrevious` existed decodes cleanly with `missedPrevious == false`.
        let flagged = charge(1, 1_500, 42, cost: dec("11.50"), start: 20, end: 80, missed: true)
        XCTAssertEqual(try roundTrip(flagged), flagged)
        var legacyObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(flagged)) as? [String: Any]
        )
        legacyObject.removeValue(forKey: "missedPrevious")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)
        let decodedLegacy = try JSONDecoder().decode(BEVChargeSession.self, from: legacyData)
        XCTAssertFalse(decodedLegacy.missedPrevious)
        XCTAssertEqual(decodedLegacy.odometer, 1_500)
    }
}

// MARK: - Contiguous trend chain segmentation

final class TrendSegmentationTests: XCTestCase {
    private let carID = UUID()

    private func snapshot(
        _ dayOffset: Double,
        _ odometer: Double,
        _ quantity: Double,
        cost: Decimal,
        full: Bool = true,
        missed: Bool = false,
        rollback: Bool = false,
        endSoC: Double? = nil
    ) -> FuelEntrySnapshot {
        let stamp = day(dayOffset)
        return FuelEntrySnapshot(
            recordID: UUID(),
            vehicleID: carID,
            date: stamp,
            odometer: odometer,
            quantity: quantity,
            totalCost: cost,
            isFull: full,
            missedPrevious: missed,
            rollbackApproved: rollback,
            endSoCPercent: endSoC,
            createdAt: stamp,
            updatedAt: stamp
        )
    }

    func testFuelChainSegmentIDBreaksAcrossMissedFillAndRollbacksWhileBridgingPartials() {
        let entries = [
            snapshot(0, 1_000, 10, cost: 35),
            snapshot(1, 1_150, 4, cost: 14, full: false),
            snapshot(2, 1_300, 6, cost: 21),
            snapshot(3, 1_600, 10, cost: 36),
            // Unlogged fill breaks chain 0 -> starts chain 1.
            snapshot(4, 2_400, 10, cost: 34, missed: true),
            snapshot(5, 2_700, 10, cost: 36),
            snapshot(6, 3_000, 12, cost: 42),
            // Approved odometer rollback breaks chain 1 -> starts chain 2.
            snapshot(7, 100, 10, cost: 35, rollback: true),
            snapshot(8, 400, 10, cost: 33),
            // Unapproved rollback + subsequent baseline also advance to a distinct chain segment.
            snapshot(9, 50, 10, cost: 30, rollback: false),
            snapshot(10, 200, 10, cost: 32),
            snapshot(11, 500, 10, cost: 30),
        ]
        let evaluated = TrendSeriesBuilder.evaluate(preset: .usMPG, fuel: entries)
        XCTAssertEqual(evaluated.efficiencyPoints.count, 6)
        XCTAssertEqual(evaluated.costPoints.count, 6)
        XCTAssertEqual(evaluated.efficiencyPoints.map(\.chainSegmentID), evaluated.costPoints.map(\.chainSegmentID))

        let segments = evaluated.efficiencyPoints.map(\.chainSegmentID)
        XCTAssertEqual(segments[0], segments[1], "Partial + closing full + next full share segment 0")
        XCTAssertLessThan(segments[1], segments[2], "Missed fill starts a new segment")
        XCTAssertEqual(segments[2], segments[3], "Contiguous fills after missed break share segment")
        XCTAssertLessThan(segments[3], segments[4], "Approved rollback starts a new segment")
        XCTAssertLessThan(segments[4], segments[5], "Unapproved rollback starts a new segment")
    }

    func testBEVChainSegmentIDBreaksAcrossMissedChargeAndRollback() {
        let sessions = [
            snapshot(0, 1_000, 40, cost: 12, endSoC: 80),
            snapshot(1, 1_100, 20, cost: 6, endSoC: 60),
            snapshot(2, 1_300, 55, cost: 15, endSoC: 80),
            // Missed charge breaks chain.
            snapshot(3, 2_200, 45, cost: 18, missed: true, endSoC: 75),
            snapshot(4, 2_400, 50, cost: 14, endSoC: 75),
            // Approved rollback breaks chain again.
            snapshot(5, 50, 30, cost: 9, rollback: true, endSoC: 80),
            snapshot(6, 250, 50, cost: 15, endSoC: 80),
        ]
        let evaluated = TrendSeriesBuilder.evaluate(preset: .bevMiles, fuel: sessions)
        XCTAssertEqual(evaluated.efficiencyPoints.map(\.chainSegmentID), [0, 0, 1, 2])
        XCTAssertEqual(evaluated.costPoints.map(\.chainSegmentID), [0, 0, 1, 2])
        XCTAssertEqual(
            evaluated.efficiencyPoints.map(\.kind),
            [.approximateRolling, .exactMatchedSoC, .exactMatchedSoC, .exactMatchedSoC]
        )
    }

    func testWeightedAverageCostPerDistanceAlwaysLiesWithinPlottedChartPointBounds() throws {
        // Regression test for P1-1: baseline charges, zero-distance top-ups at a baseline, missed-charge resets,
        // and unapproved rollback resets must never inflate weightedAverage outside [min(chartPoints), max(chartPoints)].
        let scenarios: [(String, UnitPreset, [FuelEntrySnapshot])] = [
            ("BEV single span with expensive baseline", .bevMiles, [
                snapshot(0, 1_000, 60, cost: dec("28.00"), endSoC: 80),
                snapshot(0.1, 1_000, 5, cost: dec("4.00"), endSoC: 85),
                snapshot(1, 1_200, 50, cost: dec("10.00"), endSoC: 80),
            ]),
            ("BEV missed-charge reset + zero-distance top-up at reset", .bevMiles, [
                snapshot(0, 1_000, 45, cost: dec("18.00"), endSoC: 80),
                snapshot(1, 1_200, 50, cost: dec("15.00"), endSoC: 80),
                snapshot(4, 2_500, 55, cost: dec("25.00"), missed: true, endSoC: 60),
                snapshot(4.1, 2_500, 10, cost: dec("6.00"), endSoC: 70),
                snapshot(5, 2_600, 25, cost: dec("10.00"), endSoC: 80),
                snapshot(6, 2_800, 55, cost: dec("12.00"), endSoC: 70),
            ]),
            ("BEV unapproved rollback reset", .bevKilometers, [
                snapshot(0, 10_000, 40, cost: dec("30.00"), endSoC: 80),
                snapshot(1, 10_250, 45, cost: dec("20.00"), endSoC: 80),
                snapshot(2, 100, 35, cost: dec("22.00"), rollback: false, endSoC: 80),
                snapshot(3, 300, 38, cost: dec("18.00"), endSoC: 80),
                snapshot(4, 600, 52, cost: dec("18.00"), endSoC: 80),
            ]),
            ("ICE fuel multi-span with missed break and partial", .usMPG, [
                snapshot(0, 1_000, 12, cost: dec("48.00")),
                snapshot(1, 1_150, 4, cost: dec("14.00"), full: false),
                snapshot(2, 1_300, 6, cost: dec("22.00")),
                snapshot(3, 2_100, 11, cost: dec("44.00"), missed: true),
                snapshot(4, 2_400, 10, cost: dec("30.00")),
            ]),
        ]

        for (label, preset, entries) in scenarios {
            let evaluated = TrendSeriesBuilder.evaluate(preset: preset, fuel: entries)
            let plotted = evaluated.costPoints.map(\.value)
            let minPoint = try XCTUnwrap(plotted.min(), label)
            let maxPoint = try XCTUnwrap(plotted.max(), label)
            let exactAvg = try XCTUnwrap(evaluated.exactCostPerDistance, label)
            let displayAvg = try XCTUnwrap(evaluated.costPerDistance, label)

            XCTAssertGreaterThanOrEqual(exactAvg, minPoint, "\(label): exact average \(exactAvg) < min \(minPoint)")
            XCTAssertLessThanOrEqual(exactAvg, maxPoint, "\(label): exact average \(exactAvg) > max \(maxPoint)")
            XCTAssertEqual(displayAvg, UnitConversions.roundCurrencyHalfUp(exactAvg, scale: 2), label)
        }
    }

    func testExactVsDisplayCostPerDistancePrecisionPreventsRuleMarkDrift() {
        // Regression test for P2-2: two identical $6.40 / 100 mi spans each plot at 0.0640.
        // Display precision rounds half-up to 2 places ($0.06), while exactCostPerDistance keeps 4 places (0.064)
        // so the chart RuleMark passes directly through the 0.0640 points instead of drifting 0.4 cents below them.
        for preset in [UnitPreset.usMPG, .bevMiles] {
            let entries = [
                snapshot(0, 1_000, 10, cost: dec("19.00"), endSoC: 80),
                snapshot(1, 1_100, 8, cost: dec("6.40"), endSoC: 80),
                snapshot(2, 1_200, 8, cost: dec("6.40"), endSoC: 80),
            ]
            let evaluated = TrendSeriesBuilder.evaluate(preset: preset, fuel: entries)
            XCTAssertEqual(evaluated.costPoints.map(\.value), [dec("0.064"), dec("0.064")], "\(preset)")
            XCTAssertEqual(evaluated.costPerDistance, dec("0.06"), "\(preset)")
            XCTAssertEqual(evaluated.exactCostPerDistance, dec("0.064"), "\(preset)")
        }

        // Four-decimal exact precision ($6.25 / 100 km = 0.0625 vs display 0.06).
        let metricBEV = TrendSeriesBuilder.evaluate(preset: .bevKilometers, fuel: [
            snapshot(0, 500, 20, cost: dec("11.00")),
            snapshot(1, 600, 18, cost: dec("6.25")),
        ])
        XCTAssertEqual(metricBEV.costPoints.map(\.value), [dec("0.0625")])
        XCTAssertEqual(metricBEV.costPerDistance, dec("0.06"))
        XCTAssertEqual(metricBEV.exactCostPerDistance, dec("0.0625"))
    }

    func testInvalidFuelEntryBreaksTrendChainSegmentMatchingBEV() {
        // Regression test for P3-6: an invalid fuel entry (e.g. zero or negative quantity) must break the
        // fuel chart chainSegmentID just as BEV .invalidInput does.
        let invalidZero = snapshot(2, 1_450, 0, cost: 30)
        let fuelEntries = [
            snapshot(0, 1_000, 10, cost: 35),
            snapshot(1, 1_300, 10, cost: 36),
            invalidZero,
            snapshot(3, 1_600, 10, cost: 33),
            snapshot(4, 1_900, 10, cost: 34),
        ]
        let evaluatedFuel = TrendSeriesBuilder.evaluate(preset: .usMPG, fuel: fuelEntries)
        XCTAssertEqual(evaluatedFuel.fuelNotesByID[invalidZero.recordID], .invalidQuantity)
        XCTAssertEqual(evaluatedFuel.efficiencyPoints.count, 3)
        XCTAssertEqual(evaluatedFuel.costPoints.count, 3)
        let fuelSegments = evaluatedFuel.efficiencyPoints.map(\.chainSegmentID)
        XCTAssertEqual(fuelSegments, evaluatedFuel.costPoints.map(\.chainSegmentID))
        XCTAssertLessThan(fuelSegments[0], fuelSegments[1], "Invalid fuel entry must break the chart line")
        XCTAssertEqual(fuelSegments[1], fuelSegments[2], "Subsequent contiguous fills share the new segment")

        let bevEntries = [
            snapshot(0, 1_000, 30, cost: 10, endSoC: 80),
            snapshot(1, 1_300, 30, cost: 12, endSoC: 80),
            snapshot(2, 1_450, 0, cost: 5, endSoC: 80),
            snapshot(3, 1_600, 30, cost: 11, endSoC: 80),
            snapshot(4, 1_900, 30, cost: 12, endSoC: 80),
        ]
        let evaluatedBEV = TrendSeriesBuilder.evaluate(preset: .bevMiles, fuel: bevEntries)
        let bevSegments = evaluatedBEV.efficiencyPoints.map(\.chainSegmentID)
        XCTAssertLessThan(bevSegments[0], bevSegments[1])
        XCTAssertEqual(bevSegments[1], bevSegments[2])
    }

    func testTrendSegmentationUnorderedSameDateAndCombinedMissedPartialEntries() {
        // 1. Unordered input produces identical segmented evaluation as canonical order (ICE & BEV).
        let canonicalFuel = [
            snapshot(0, 1_000, 10, cost: 35),
            snapshot(1, 1_300, 10, cost: 36),
            snapshot(2, 2_000, 10, cost: 34, missed: true),
            snapshot(3, 2_300, 10, cost: 35),
        ]
        let expectedFuel = TrendSeriesBuilder.evaluate(preset: .usMPG, fuel: canonicalFuel)
        for perm in permutations(canonicalFuel) {
            XCTAssertEqual(TrendSeriesBuilder.evaluate(preset: .usMPG, fuel: perm), expectedFuel)
        }

        let canonicalBEV = [
            snapshot(0, 1_000, 40, cost: 12, endSoC: 80),
            snapshot(1, 1_200, 50, cost: 15, endSoC: 80),
            snapshot(2, 2_000, 45, cost: 18, missed: true, endSoC: 70),
            snapshot(3, 2_200, 40, cost: 14, endSoC: 70),
        ]
        let expectedBEV = TrendSeriesBuilder.evaluate(preset: .bevMiles, fuel: canonicalBEV)
        for perm in permutations(canonicalBEV) {
            XCTAssertEqual(TrendSeriesBuilder.evaluate(preset: .bevMiles, fuel: perm), expectedBEV)
        }

        // 2. Same-date entries (road-trip multi-fill day + same-odometer split stop) sort deterministically.
        let sameDay = day(5)
        let morning = FuelEntrySnapshot(
            recordID: UUID(), vehicleID: carID, date: sameDay, odometer: 1_000, quantity: 10, totalCost: 35,
            createdAt: sameDay, updatedAt: sameDay
        )
        let midday = FuelEntrySnapshot(
            recordID: UUID(), vehicleID: carID, date: sameDay, odometer: 1_300, quantity: 10, totalCost: 30,
            createdAt: sameDay.addingTimeInterval(60), updatedAt: sameDay
        )
        let splitTopUp = FuelEntrySnapshot(
            recordID: UUID(), vehicleID: carID, date: sameDay, odometer: 1_300, quantity: 2, totalCost: 6,
            createdAt: sameDay.addingTimeInterval(120), updatedAt: sameDay
        )
        let evening = FuelEntrySnapshot(
            recordID: UUID(), vehicleID: carID, date: sameDay, odometer: 1_600, quantity: 12, totalCost: 36,
            createdAt: sameDay.addingTimeInterval(180), updatedAt: sameDay
        )
        let sameDateEval = TrendSeriesBuilder.evaluate(
            preset: .usMPG, fuel: [evening, splitTopUp, morning, midday]
        )
        XCTAssertEqual(sameDateEval.efficiencyPoints.map(\.id), [midday.recordID, evening.recordID])
        XCTAssertEqual(sameDateEval.efficiencyPoints.map(\.chainSegmentID), [0, 0])
        // Split top-up ($6 at 1,300) raises midday's cost point from $30/300 ($0.10) to $36/300 ($0.12).
        XCTAssertEqual(sameDateEval.costPoints.map(\.value), [dec("0.12"), dec("0.12")])

        // 3. Combined missed + partial fill breaks chain, discards unanchored partials, and starts fresh at next full fill.
        let missedPartial = snapshot(2, 2_000, 4, cost: 14, full: false, missed: true)
        let unanchoredPartial = snapshot(3, 2_100, 3, cost: 11, full: false)
        let freshFullBaseline = snapshot(4, 2_200, 8, cost: 28, full: true)
        let postBaselineFull = snapshot(5, 2_500, 10, cost: 36, full: true)
        let combinedEval = TrendSeriesBuilder.evaluate(preset: .usMPG, fuel: [
            snapshot(0, 1_000, 10, cost: 35),
            snapshot(1, 1_300, 10, cost: 33),
            missedPartial,
            unanchoredPartial,
            freshFullBaseline,
            postBaselineFull,
        ])
        XCTAssertEqual(combinedEval.fuelNotesByID[missedPartial.recordID], .missedBreak)
        XCTAssertEqual(combinedEval.fuelNotesByID[unanchoredPartial.recordID], .partialPending)
        XCTAssertEqual(combinedEval.fuelNotesByID[freshFullBaseline.recordID], .initialBaseline)
        XCTAssertEqual(combinedEval.efficiencyPoints.count, 2)
        XCTAssertEqual(combinedEval.costPoints.count, 2)
        XCTAssertLessThan(combinedEval.efficiencyPoints[0].chainSegmentID, combinedEval.efficiencyPoints[1].chainSegmentID)
        // Only postBaselineFull ($36 over 300 mi = $0.12) counts in the new segment; unanchored partials never leak in.
        XCTAssertEqual(combinedEval.costPoints.map(\.value), [dec("0.11"), dec("0.12")])
    }

    func testPartialThenInvalidQuantityAdvancesSegmentWithoutClearingPendingCost() throws {
        // Regression test for P3-A: partial -> .invalidQuantity -> full must advance chainSegmentID
        // without wiping the pending partial cost.
        let invalidRow = snapshot(3, 1_500, 0, cost: 99)
        let entries = [
            snapshot(0, 1_000, 10, cost: dec("35.00")),
            snapshot(1, 1_300, 10, cost: dec("36.00")),
            snapshot(2, 1_450, 4, cost: dec("14.00"), full: false),
            invalidRow,
            snapshot(4, 1_600, 6, cost: dec("22.00"), full: true),
        ]
        let evaluated = TrendSeriesBuilder.evaluate(preset: .usMPG, fuel: entries)
        XCTAssertEqual(evaluated.fuelNotesByID[invalidRow.recordID], .invalidQuantity)
        XCTAssertEqual(evaluated.efficiencyPoints.count, 2)
        XCTAssertEqual(evaluated.costPoints.count, 2)
        XCTAssertEqual(evaluated.efficiencyPoints.map(\.chainSegmentID), [0, 1])
        XCTAssertEqual(evaluated.costPoints.map(\.chainSegmentID), [0, 1])
        XCTAssertEqual(try XCTUnwrap(evaluated.efficiencyPoints.last?.value), 30.0, accuracy: 1e-9)
        // ($14 + $22) / 300 = $0.12/mi (not $22 / 300 = $0.0733/mi).
        XCTAssertEqual(evaluated.costPoints.map(\.value), [dec("0.12"), dec("0.12")])
        XCTAssertEqual(evaluated.exactCostPerDistance, dec("0.12"))
        XCTAssertEqual(evaluated.costPerDistance, dec("0.12"))

        // Also verify full -> .invalidQuantity -> zero-distance full preserves last closed span & segment IDs.
        let day5 = day(5)
        let closedAt1300 = FuelEntrySnapshot(
            recordID: UUID(), vehicleID: carID, date: day5, odometer: 1_300, quantity: 10, totalCost: 30,
            createdAt: day5, updatedAt: day5
        )
        let invalidAt1300 = FuelEntrySnapshot(
            recordID: UUID(), vehicleID: carID, date: day5, odometer: 1_300, quantity: -1, totalCost: 80,
            createdAt: day5.addingTimeInterval(30), updatedAt: day5
        )
        let topUpAt1300 = FuelEntrySnapshot(
            recordID: UUID(), vehicleID: carID, date: day5, odometer: 1_300, quantity: 2, totalCost: 6,
            createdAt: day5.addingTimeInterval(60), updatedAt: day5
        )
        let zeroAfterInvalid = TrendSeriesBuilder.evaluate(preset: .usMPG, fuel: [
            snapshot(0, 1_000, 10, cost: 35),
            closedAt1300,
            invalidAt1300,
            topUpAt1300,
            snapshot(6, 1_600, 10, cost: 36),
        ])
        XCTAssertEqual(zeroAfterInvalid.efficiencyPoints.map(\.chainSegmentID), [0, 1])
        XCTAssertEqual(zeroAfterInvalid.costPoints.map(\.chainSegmentID), [0, 1])
        XCTAssertEqual(zeroAfterInvalid.costPoints.map(\.value), [dec("0.12"), dec("0.12")])
        XCTAssertEqual(zeroAfterInvalid.exactCostPerDistance, dec("0.12"))
    }

    func testTrailingPartialAndZeroDistanceStopsKeepTrendAverageAlignedWithChartPoints() {
        // Two $0.12/mi spans + $28 partial 100 mi later: chart plots [0.12, 0.12] and average stays 0.12 (not 0.14).
        let trailingEval = TrendSeriesBuilder.evaluate(preset: .usMPG, fuel: [
            snapshot(0, 1_000, 10, cost: dec("36.00")),
            snapshot(1, 1_300, 10, cost: dec("36.00")),
            snapshot(2, 1_600, 10, cost: dec("36.00")),
            snapshot(3, 1_700, 7, cost: dec("28.00"), full: false),
        ])
        XCTAssertEqual(trailingEval.costPoints.map(\.value), [dec("0.12"), dec("0.12")])
        XCTAssertEqual(trailingEval.validDistance, 600, accuracy: 1e-9)
        XCTAssertEqual(trailingEval.costPerDistance, dec("0.12"))
        XCTAssertEqual(trailingEval.exactCostPerDistance, dec("0.12"))
        XCTAssertEqual(trailingEval.energySpend, dec("136.00"))

        // Split baseline stop ($40 full + $7 partial at 1,000) followed by $10 partial + $20 full at 1,100.
        let t0 = day(0)
        let t1 = day(1)
        let splitBaselineEval = TrendSeriesBuilder.evaluate(preset: .usMPG, fuel: [
            FuelEntrySnapshot(
                recordID: UUID(), vehicleID: carID, date: t0, odometer: 1_000, quantity: 10, totalCost: 40,
                isFull: true, createdAt: t0, updatedAt: t0
            ),
            FuelEntrySnapshot(
                recordID: UUID(), vehicleID: carID, date: t0, odometer: 1_000, quantity: 2, totalCost: 7,
                isFull: false, createdAt: t0.addingTimeInterval(60), updatedAt: t0
            ),
            FuelEntrySnapshot(
                recordID: UUID(), vehicleID: carID, date: t1, odometer: 1_100, quantity: 3, totalCost: 10,
                isFull: false, createdAt: t1, updatedAt: t1
            ),
            FuelEntrySnapshot(
                recordID: UUID(), vehicleID: carID, date: t1, odometer: 1_100, quantity: 5, totalCost: 20,
                isFull: true, createdAt: t1.addingTimeInterval(60), updatedAt: t1
            ),
        ])
        XCTAssertEqual(splitBaselineEval.costPoints.map(\.value), [dec("0.30")])
        XCTAssertEqual(splitBaselineEval.exactCostPerDistance, dec("0.30"))
        XCTAssertEqual(splitBaselineEval.costPerDistance, dec("0.30"))
    }

    func testPropertyFuelWeightedAverageCostPerDistanceAlwaysLiesWithinChartPointBounds() throws {
        // Deterministic SplitMix64 generator exercising 500 histories with partial fills, trailing partials,
        // zero-distance stops, missed fills, approved/unapproved rollbacks, invalid rows, and shuffled order.
        struct SplitMix64 {
            var state: UInt64

            mutating func next() -> UInt64 {
                state &+= 0x9e37_79b9_7f4a_7c15
                var z = state
                z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
                z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
                return z ^ (z >> 31)
            }

            mutating func int(in range: ClosedRange<Int>) -> Int {
                let span = UInt64(range.upperBound - range.lowerBound + 1)
                return range.lowerBound + Int(next() % span)
            }

            mutating func chance(_ percent: Int) -> Bool {
                int(in: 1...100) <= percent
            }
        }

        var rng = SplitMix64(state: 0x676c_6f76_6562_6f6f)
        var nonEmptyChartTrials = 0
        var partialTrialsWithPoints = 0
        var trailingPartialTrialsWithPoints = 0
        var zeroDistanceTrialsWithPoints = 0

        for trial in 0..<500 {
            let count = rng.int(in: 1...24)
            var currentOdoTenths = rng.int(in: 0...500_000)
            var currentDay = 0.0
            var entries: [FuelEntrySnapshot] = []
            entries.reserveCapacity(count)

            var hasPartial = false
            var hasZeroDistance = false

            for stepIndex in 0..<count {
                let isRollback = stepIndex > 0 && rng.chance(10)
                let isZeroStep = !isRollback && stepIndex > 0 && rng.chance(18)
                if isRollback {
                    let drop = rng.int(in: 1...max(1, min(currentOdoTenths, 50_000)))
                    currentOdoTenths = max(0, currentOdoTenths - drop)
                } else if !isZeroStep {
                    currentOdoTenths += rng.int(in: 1...4_500)
                } else {
                    hasZeroDistance = true
                }

                if !isZeroStep || rng.chance(50) {
                    currentDay += Double(rng.int(in: 0...14))
                }
                let stamp = day(currentDay).addingTimeInterval(Double(stepIndex) * 30)

                let isInvalid = rng.chance(8)
                let quantity = isInvalid
                    ? (rng.chance(50) ? 0.0 : -Double(rng.int(in: 1...50)) / 10.0)
                    : Double(rng.int(in: 5...200)) / 10.0
                let isFull = !rng.chance(38)
                if !isFull && !isInvalid { hasPartial = true }
                let missed = rng.chance(12)
                let rollbackApproved = rng.chance(55)
                let cents = rng.chance(6) ? 0 : rng.int(in: 50...12_500)
                let cost = Decimal(cents) / Decimal(100)

                entries.append(FuelEntrySnapshot(
                    recordID: UUID(),
                    vehicleID: carID,
                    date: stamp,
                    odometer: Double(currentOdoTenths) / 10.0,
                    quantity: quantity,
                    totalCost: cost,
                    isFull: isFull,
                    missedPrevious: missed,
                    rollbackApproved: rollbackApproved,
                    createdAt: stamp,
                    updatedAt: stamp
                ))
            }

            let endsWithValidPartial = entries.last { $0.quantity > 0 }.map { !$0.isFull && !$0.missedPrevious } ?? false

            // Shuffle input order deterministically to verify canonical-sort invariance too.
            var shuffled = entries
            if shuffled.count > 1 {
                for idx in stride(from: shuffled.count - 1, through: 1, by: -1) {
                    let swapIdx = rng.int(in: 0...idx)
                    shuffled.swapAt(idx, swapIdx)
                }
            }

            let preset: UnitPreset = trial.isMultiple(of: 2) ? .usMPG : .metricLPer100km
            let evaluated = TrendSeriesBuilder.evaluate(preset: preset, fuel: shuffled)
            let directCost = FuelCalculator.calculateCostSummary(entries: shuffled.map {
                FuelFillEntry(
                    id: $0.recordID, date: $0.date, odometer: $0.odometer,
                    quantity: preset.quantityInEfficiencyUnit($0.quantity), totalCost: $0.totalCost,
                    isFull: $0.isFull, missedPrevious: $0.missedPrevious, rollbackApproved: $0.rollbackApproved,
                    createdAt: $0.createdAt
                )
            })

            XCTAssertEqual(evaluated.validDistance, directCost.validDistance, accuracy: 1e-9, "trial \(trial)")
            XCTAssertEqual(evaluated.costPoints.isEmpty, evaluated.exactCostPerDistance == nil, "trial \(trial)")
            XCTAssertEqual(evaluated.costPoints.isEmpty, evaluated.costPerDistance == nil, "trial \(trial)")

            guard !evaluated.costPoints.isEmpty else { continue }
            nonEmptyChartTrials += 1
            if hasPartial { partialTrialsWithPoints += 1 }
            if endsWithValidPartial { trailingPartialTrialsWithPoints += 1 }
            if hasZeroDistance { zeroDistanceTrialsWithPoints += 1 }

            let plotted = evaluated.costPoints.map(\.value)
            let minPoint = try XCTUnwrap(plotted.min(), "trial \(trial)")
            let maxPoint = try XCTUnwrap(plotted.max(), "trial \(trial)")
            let exactAvg = try XCTUnwrap(evaluated.exactCostPerDistance, "trial \(trial)")
            let displayAvg = try XCTUnwrap(evaluated.costPerDistance, "trial \(trial)")

            XCTAssertGreaterThanOrEqual(
                exactAvg, minPoint, "trial \(trial): exactAvg \(exactAvg) < minPoint \(minPoint)"
            )
            XCTAssertLessThanOrEqual(
                exactAvg, maxPoint, "trial \(trial): exactAvg \(exactAvg) > maxPoint \(maxPoint)"
            )
            XCTAssertEqual(exactAvg, directCost.exactCostPerDistance, "trial \(trial)")
            XCTAssertEqual(displayAvg, directCost.costPerDistance, "trial \(trial)")
            let roundingDelta = displayAvg >= exactAvg ? (displayAvg - exactAvg) : (exactAvg - displayAvg)
            XCTAssertLessThanOrEqual(roundingDelta, dec("0.005"), "trial \(trial)")
        }

        XCTAssertGreaterThan(nonEmptyChartTrials, 300)
        XCTAssertGreaterThan(partialTrialsWithPoints, 200)
        XCTAssertGreaterThan(trailingPartialTrialsWithPoints, 50)
        XCTAssertGreaterThan(zeroDistanceTrialsWithPoints, 150)
    }
}
