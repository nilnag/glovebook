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
        start: Double? = nil, end: Double? = nil, rollback: Bool = false
    ) -> BEVChargeSession {
        BEVChargeSession(
            date: day(dayOffset), odometer: odometer, kWhAdded: kWh, totalCost: cost,
            startSoCPercent: start, endSoCPercent: end, rollbackApproved: rollback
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
        XCTAssertEqual(summary.costPerDistance, dec("0.12"))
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
}
