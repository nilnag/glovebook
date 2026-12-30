import Foundation
import XCTest
@testable import GlovebookCore

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
}()

private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0) -> Date {
    utc.date(from: DateComponents(
        year: year, month: month, day: day, hour: hour, minute: minute, second: second
    ))!
}

// MARK: - Maintenance reminders

final class MaintenanceReminderTests: XCTestCase {
    private func evaluate(
        months: Int? = nil,
        distance: Double? = nil,
        lastDate: Date? = nil,
        lastOdometer: Double? = nil,
        now: Date = day(2025, 6, 1),
        odometer: Double? = nil,
        km: Bool = false,
        thresholds: ReminderThresholds = ReminderThresholds()
    ) -> ReminderEvaluation {
        MaintenanceReminderEvaluator.evaluate(
            MaintenanceRuleInput(
                title: "Oil",
                intervalMonths: months,
                intervalDistance: distance,
                lastServiceDate: lastDate,
                lastServiceOdometer: lastOdometer
            ),
            currentDate: now,
            currentOdometer: odometer,
            usesKilometers: km,
            thresholds: thresholds,
            calendar: utc
        )
    }

    private func distanceStatus(remaining: Double, km: Bool = false) -> ReminderStatus {
        evaluate(distance: 5_000, lastOdometer: 10_000, odometer: 15_000 - remaining, km: km).status
    }

    func testStatusPrecedence() {
        XCTAssertLessThan(ReminderStatus.ok, .soon)
        XCTAssertLessThan(ReminderStatus.soon, .due)
        XCTAssertLessThan(ReminderStatus.due, .overdue)
    }

    func testDefaultThresholds() {
        let thresholds = ReminderThresholds()
        XCTAssertEqual(thresholds.soonDays, 30)
        XCTAssertEqual(thresholds.soonDistance(usesKilometers: false), 500)
        XCTAssertEqual(thresholds.soonDistance(usesKilometers: true), 800)
    }

    func testDateOnlyBoundaries() {
        // Due 2025-07-01.
        let last = day(2025, 1, 1)
        let cases: [(Date, Int, ReminderStatus)] = [
            (day(2025, 5, 31), 31, .ok),
            (day(2025, 6, 1), 30, .soon),
            (day(2025, 6, 30), 1, .soon),
            (day(2025, 7, 1), 0, .due),
            (day(2025, 7, 2), -1, .overdue),
        ]
        for (now, days, status) in cases {
            let result = evaluate(months: 6, lastDate: last, now: now)
            XCTAssertEqual(result.dueInDays, days)
            XCTAssertEqual(result.status, status, "\(days) days")
            XCTAssertEqual(result.nextDueDate, day(2025, 7, 1))
            XCTAssertNil(result.dueInDistance)
            XCTAssertNil(result.nextDueOdometer)
        }
    }

    func testDaysCountWholeCalendarDaysNotHours() {
        let last = day(2025, 1, 1, hour: 8)
        XCTAssertEqual(evaluate(months: 6, lastDate: last, now: day(2025, 7, 1, hour: 23)).status, .due)
        XCTAssertEqual(evaluate(months: 6, lastDate: last, now: day(2025, 6, 30, hour: 23)).dueInDays, 1)
    }

    func testDaysAcrossDaylightSavingChange() {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        func local(_ month: Int, _ day: Int) -> Date {
            newYork.date(from: DateComponents(year: 2025, month: month, day: day, hour: 12))!
        }
        let result = MaintenanceReminderEvaluator.evaluate(
            MaintenanceRuleInput(title: "Tires", intervalMonths: 1, lastServiceDate: local(2, 10)),
            currentDate: local(3, 8), currentOdometer: nil, usesKilometers: false, calendar: newYork
        )
        XCTAssertEqual(result.dueInDays, 2)
    }

    func testMileBoundaries() {
        XCTAssertEqual(distanceStatus(remaining: 500.1), .ok)
        XCTAssertEqual(distanceStatus(remaining: 500), .soon)
        XCTAssertEqual(distanceStatus(remaining: 0.1), .soon)
        XCTAssertEqual(distanceStatus(remaining: 0), .due)
        XCTAssertEqual(distanceStatus(remaining: -0.1), .overdue)
    }

    func testKilometerBoundaries() {
        XCTAssertEqual(distanceStatus(remaining: 800.1, km: true), .ok)
        XCTAssertEqual(distanceStatus(remaining: 800, km: true), .soon)
        XCTAssertEqual(distanceStatus(remaining: 800, km: false), .ok)
    }

    func testDistanceOnlyReportsValues() {
        let result = evaluate(distance: 5_000, lastOdometer: 10_000, odometer: 12_000)
        XCTAssertEqual(result.nextDueOdometer, 15_000)
        XCTAssertEqual(result.dueInDistance, 3_000)
        XCTAssertNil(result.dueInDays)
        XCTAssertEqual(result.status, .ok)
    }

    func testBinaryNoiseDoesNotHideDue() {
        let result = evaluate(distance: 0.2, lastOdometer: 0.1, odometer: 0.3)
        XCTAssertEqual(result.dueInDistance, 0)
        XCTAssertEqual(result.status, .due)
    }

    func testWhicheverComesFirst() {
        func combined(now: Date, odometer: Double) -> ReminderStatus {
            evaluate(
                months: 6, distance: 5_000, lastDate: day(2025, 1, 1), lastOdometer: 10_000,
                now: now, odometer: odometer
            ).status
        }
        XCTAssertEqual(combined(now: day(2025, 2, 1), odometer: 11_000), .ok)
        XCTAssertEqual(combined(now: day(2025, 2, 1), odometer: 15_001), .overdue)
        XCTAssertEqual(combined(now: day(2025, 7, 2), odometer: 11_000), .overdue)
        XCTAssertEqual(combined(now: day(2025, 7, 1), odometer: 14_600), .due)
        XCTAssertEqual(combined(now: day(2025, 6, 15), odometer: 11_000), .soon)
    }

    func testMonthEndClamping() {
        XCTAssertEqual(evaluate(months: 1, lastDate: day(2024, 1, 31)).nextDueDate, day(2024, 2, 29))
        XCTAssertEqual(evaluate(months: 1, lastDate: day(2025, 1, 31)).nextDueDate, day(2025, 2, 28))
        XCTAssertEqual(evaluate(months: 12, lastDate: day(2024, 2, 29)).nextDueDate, day(2025, 2, 28))
    }

    func testInvalidIntervalsAreIgnored() {
        for months in [0, -6, Int.min, Int.max] {
            let result = evaluate(months: months, lastDate: day(2020, 1, 1))
            XCTAssertNil(result.nextDueDate)
            XCTAssertNil(result.dueInDays)
            XCTAssertEqual(result.status, .ok)
        }
        for distance in [0, -5_000, .nan, .infinity] as [Double] {
            let result = evaluate(distance: distance, lastOdometer: 10_000, odometer: 90_000)
            XCTAssertNil(result.nextDueOdometer)
            XCTAssertNil(result.dueInDistance)
            XCTAssertEqual(result.status, .ok)
        }
    }

    func testNonFiniteOrMissingOdometers() {
        for current in [nil, .nan, .infinity, -.infinity] as [Double?] {
            let result = evaluate(distance: 5_000, lastOdometer: 10_000, odometer: current)
            XCTAssertEqual(result.nextDueOdometer, 15_000)
            XCTAssertNil(result.dueInDistance)
            XCTAssertEqual(result.status, .ok)
        }
        for last in [nil, .nan, .infinity] as [Double?] {
            XCTAssertNil(evaluate(distance: 5_000, lastOdometer: last, odometer: 90_000).nextDueOdometer)
        }
    }

    func testInvalidDistanceStillLetsDateDecide() {
        let result = evaluate(
            months: 1, distance: .nan, lastDate: day(2025, 1, 1), lastOdometer: 1, odometer: 2
        )
        XCTAssertEqual(result.status, .overdue)
    }

    func testNegativeThresholdsClampToZero() {
        let thresholds = ReminderThresholds(soonDays: -5, soonMiles: -1, soonKilometers: .nan)
        XCTAssertEqual(thresholds.soonDistance(usesKilometers: false), 0)
        XCTAssertEqual(thresholds.soonDistance(usesKilometers: true), 0)
        func status(now: Date) -> ReminderStatus {
            evaluate(months: 1, lastDate: day(2025, 1, 1), now: now, thresholds: thresholds).status
        }
        XCTAssertEqual(status(now: day(2025, 1, 31)), .ok)
        XCTAssertEqual(status(now: day(2025, 2, 1)), .due)
    }

    func testCodableRoundTrip() throws {
        let rule = MaintenanceRuleInput(
            title: "Oil", intervalMonths: 6, intervalDistance: 5_000,
            lastServiceDate: day(2025, 1, 31), lastServiceOdometer: 12_345.6
        )
        let thresholds = ReminderThresholds(soonDays: 14, soonMiles: 250, soonKilometers: 400)
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(MaintenanceRuleInput.self, from: encoder.encode(rule)), rule)
        XCTAssertEqual(try decoder.decode(ReminderThresholds.self, from: encoder.encode(thresholds)), thresholds)
        XCTAssertEqual(
            try decoder.decode([ReminderStatus].self, from: encoder.encode([ReminderStatus.overdue])), [.overdue]
        )
    }
}

final class LatestOdometerTests: XCTestCase {
    private let car = UUID(), start = day(2026, 1, 1)

    private func vehicle(_ reading: Double? = nil, on date: Date? = nil, updatedAt: Date? = nil) -> VehicleSnapshot {
        VehicleSnapshot(
            recordID: car, name: "Wagon", unitPresetRaw: "usMPG", odometerReading: reading, odometerReadingDate: date,
            updatedAt: updatedAt ?? start
        )
    }

    private func fuel(_ odometer: Double, days: Double, vehicle: UUID? = nil) -> FuelEntrySnapshot {
        FuelEntrySnapshot(
            recordID: UUID(), vehicleID: vehicle ?? car, date: start + days * 86_400, odometer: odometer, quantity: 10,
            totalCost: 35, createdAt: start, updatedAt: start
        )
    }

    private func service(_ odometer: Double?, days: Double) -> ServiceEntrySnapshot {
        ServiceEntrySnapshot(
            recordID: UUID(), vehicleID: car, date: start + days * 86_400, odometer: odometer, category: .tires,
            title: "Tires", totalCost: 1, createdAt: start, updatedAt: start
        )
    }

    func testNewestReadingWinsWhateverItsSource() {
        let fills = [fuel(12_000, days: 2), fuel(90_000, days: 9, vehicle: UUID())]
        func latest(_ vehicle: VehicleSnapshot, _ services: [ServiceEntrySnapshot] = []) -> Double? {
            LatestOdometer.reading(vehicle: vehicle, fuel: fills, services: services)
        }
        XCTAssertNil(LatestOdometer.reading(vehicle: vehicle(), fuel: [], services: [service(nil, days: 1)]))
        XCTAssertEqual(latest(vehicle()), 12_000, "Other vehicles do not count")
        XCTAssertEqual(latest(vehicle(), [service(11_000, days: 3), service(nil, days: 4)]), 11_000)
        XCTAssertEqual(latest(vehicle(), [service(12_500, days: 2)]), 12_500, "The higher reading wins at the same time")
        XCTAssertEqual(latest(vehicle(15_001, on: start)), 12_000)
        XCTAssertEqual(latest(vehicle(15_001, on: start + 5 * 86_400)), 15_001)
        // Without a date, the vehicle's last edit counts instead.
        XCTAssertEqual(latest(vehicle(15_001, updatedAt: start + 5 * 86_400)), 15_001)
        XCTAssertEqual(latest(vehicle(15_001, updatedAt: start)), 12_000)
    }

    func testLimitAndExcludedEntry() {
        let fills = [fuel(10_000, days: 1), fuel(11_000, days: 2), fuel(12_000, days: 3)]
        func latest(upTo days: Double, excluding id: UUID? = nil) -> Double? {
            LatestOdometer.reading(
                vehicle: vehicle(), fuel: fills, services: [], upTo: start + days * 86_400, excludingFuelID: id
            )
        }
        XCTAssertEqual(latest(upTo: 2), 11_000)
        XCTAssertEqual(latest(upTo: 2, excluding: fills[1].recordID), 10_000)
        XCTAssertNil(latest(upTo: 0))
    }
}

// MARK: - CSV parsing and serializing

final class CSVParserTests: XCTestCase {
    private func assertParseError(
        _ text: String, line: Int, file: StaticString = #filePath, sourceLine: UInt = #line
    ) {
        XCTAssertThrowsError(try CSVEngine.parse(text), file: file, line: sourceLine) { error in
            XCTAssertEqual((error as? CSVParseError)?.line, line, file: file, line: sourceLine)
        }
    }

    func testQuotedCommasQuotesAndNewlines() throws {
        let document = try CSVEngine.parse("a,b\r\n\"x, y\",\"say \"\"hi\"\"\"\r\n\"one\ntwo\",\"three\r\nfour\"\r\nlast,row\r\n")
        XCTAssertEqual(document.headers, ["a", "b"])
        XCTAssertEqual(document.rows, [["x, y", "say \"hi\""], ["one\ntwo", "three\r\nfour"], ["last", "row"]])
        XCTAssertEqual(document.rowLineNumbers, [2, 3, 6])
    }

    func testEveryLineEndingWithAndWithoutTrailingNewline() throws {
        for newline in ["\n", "\r\n", "\r"] {
            for ending in ["", newline] {
                let document = try CSVEngine.parse(["a,b", "1,2", "3,"].joined(separator: newline) + ending)
                XCTAssertEqual(document.rows, [["1", "2"], ["3", ""]])
                XCTAssertEqual(document.rowLineNumbers, [2, 3])
            }
        }
    }

    func testUTF8AndByteOrderMark() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data("café,€\nnaïve,🚗\n".utf8)
        let document = try CSVEngine.parse(String(decoding: data, as: UTF8.self))
        XCTAssertEqual(document.headers, ["café", "€"])
        XCTAssertEqual(document.rows, [["naïve", "🚗"]])
    }

    func testBlankLinesAreSkippedButCounted() throws {
        let document = try CSVEngine.parse("a\n\n1\n\n\"\"\n")
        XCTAssertEqual(document.rows, [["1"], [""]])
        XCTAssertEqual(document.rowLineNumbers, [3, 5])
    }

    func testEmptyInput() throws {
        for text in ["", "\u{FEFF}", "\r\n"] {
            XCTAssertEqual(try CSVEngine.parse(text), CSVDocument(headers: [], rows: [], rowLineNumbers: []))
        }
    }

    func testMalformedQuotesReportLine() {
        assertParseError("a,b\n1,2\n3,\"open\nstill open\n", line: 3)
        assertParseError("a\n\"line one\nline two\"\n\"open", line: 4)
        assertParseError("a,b\r\n1,2\r\n3,ab\"c\r\n", line: 3)
        assertParseError("a\n\"x\"y\n", line: 2)
        assertParseError("\"", line: 1)
    }

    func testSerializeQuotesOnlyWhenNeeded() {
        XCTAssertEqual(
            CSVEngine.serialize(headers: ["a", "b"], rows: [["x, y", "say \"hi\""], ["1\r\n2", "plain"]]),
            "a,b\r\n\"x, y\",\"say \"\"hi\"\"\"\r\n\"1\r\n2\",plain\r\n"
        )
    }

    func testSerializeRoundTripKeepsLoneEmptyField() throws {
        let rows = [["a"], [""], ["b"]]
        XCTAssertEqual(try CSVEngine.parse(CSVEngine.serialize(headers: ["h"], rows: rows)).rows, rows)
    }

    func testFormulaNeutralization() throws {
        let unsafe = [
            "=1+1", "+cmd", "-1+1", "-", "@SUM(A1)", "\tx", "\rx", " =1+1", "\n=1+1", "\nplain", "\u{000B}=1+1",
            "\u{000C}=1+1", "\u{FEFF}=1+1", "\u{00A0}@x", "\0=1+1", "' =1+1", " -5",
        ]
        let safe = ["-12.50", "+5", "-.5", "-1e-7", "0", "plain", "a=b", "", " plain", "'plain", " ", "'"]
        func roundTrip(_ row: [String], neutralize: Bool) throws -> [String] {
            let headers = row.indices.map { "h\($0)" }
            let text = CSVEngine.serialize(headers: headers, rows: [row], neutralizeFormulas: neutralize)
            return try CSVEngine.parse(text).rows[0]
        }
        XCTAssertEqual(try roundTrip(unsafe, neutralize: true), unsafe.map { "'" + $0 })
        XCTAssertEqual(try roundTrip(safe, neutralize: true), safe)
        XCTAssertEqual(try roundTrip(unsafe, neutralize: false), unsafe)
    }

    func testQuoteFollowedByCombiningMarkIsEscaped() throws {
        let value = "a\"\u{0301},b\""
        let text = CSVEngine.serialize(headers: ["h", "i"], rows: [[value, "next"]])
        XCTAssertEqual(Array(text.utf8), Array("h,i\r\n\"a\"\"\u{0301},b\"\"\",next\r\n".utf8))
        XCTAssertEqual(try CSVEngine.parse(text).rows, [[value, "next"]])
    }
}

// MARK: - Fuel import and export

final class FuelCSVTests: XCTestCase {
    private func importOne(
        _ text: String, _ preset: CSVImportPreset, price: CSVPriceColumnMode = .requireExplicit, strip: Bool? = nil,
        zone: TimeZone = .gmt
    ) throws -> CSVFuelRow {
        let result = try CSVEngine.importFuelCSV(
            text, preset: preset, priceColumnMode: price, stripFormulaPrefix: strip, defaultTimeZone: zone
        )
        XCTAssertEqual(result.rowErrors, [])
        XCTAssertEqual(result.rows.count, 1)
        return try XCTUnwrap(result.rows.first)
    }

    func testFuellyPreset() throws {
        let row = try importOne("""
        car_name,model,mpg,Odometer,miles,Gallons,price,city_percentage,fuelup_date,date_added,tags,notes,missed_fuelup,partial_fuelup,receipt
        Car,Civic,31.2,12345,310.5,10.123,$35.42,55,2025-03-04,2025-03-05,,"Shell, Main St",1,1,r1.jpg
        """, .fuelly, price: .totalCost)
        XCTAssertEqual(row, CSVFuelRow(
            date: day(2025, 3, 4), odometer: 12_345, quantity: 10.123, totalCost: Decimal(string: "35.42")!,
            isFull: false, missedPrevious: true, notes: "Shell, Main St", receiptFilename: "r1.jpg"
        ))
    }

    func testFuellyPrefersTotalCostAndNeverReadsCityPercentageAsMoney() throws {
        let row = try importOne("price,total_cost,date,miles,liters\n3.50,35.00,3/4/25,100,10\n", .fuelly)
        XCTAssertEqual(row.totalCost, 35)
        XCTAssertEqual(row.date, day(2025, 3, 4))
        XCTAssertThrowsError(try CSVEngine.importFuelCSV(
            "date,odometer,gallons,city_percentage\n2025-01-01,1,1,55\n", preset: .fuelly
        ))
    }

    func testFuellyPriceColumnNeedsAnExplicitMeaning() throws {
        func file(_ quantity: String, _ price: String) -> String {
            "date,odometer,gallons,price\n2025-01-01,1,\(quantity),\(price)\n"
        }
        XCTAssertThrowsError(try CSVEngine.importFuelCSV(file("10", "3.50"), preset: .fuelly)) { error in
            XCTAssertEqual(error as? CSVParseError, CSVParseError(
                line: 1,
                message: "Ambiguous 'price' column: specify priceColumnMode (.unitPrice or .totalCost) "
                    + "or include a 'total_cost' column."
            ))
        }
        for (quantity, price, total) in [
            ("10", "3.50", "35.00"), ("10.123", "3.499", "35.42"), ("10", "$3.50", "35"), ("0.5", "2.01", "1.01"),
        ] {
            let row = try importOne(file(quantity, price), .fuelly, price: .unitPrice)
            XCTAssertEqual(row.totalCost, Decimal(string: total)!, "\(quantity) × \(price)")
        }
        XCTAssertEqual(try importOne(file("10", "35.42"), .fuelly, price: .totalCost).totalCost, Decimal(string: "35.42")!)

        // "3,499" may be a decimal comma, and 1e100 × 1e100 overflows.
        for (quantity, price) in [("10", "\"3,499\""), ("10", "-1"), ("10", "3.5x"), ("10", "$"), ("1e100", "1e100")] {
            let result = try CSVEngine.importFuelCSV(file(quantity, price), preset: .fuelly, priceColumnMode: .unitPrice)
            XCTAssertEqual(result.rowErrors.map(\.line), [2], price)
        }
    }

    func testCostColumnPrecedence() throws {
        let text = "date,odometer,gallons,price,unit_price,total_cost\n2025-01-01,1,10,9,2,35\n2025-01-02,2,10,9,2,\n"
            + "2025-01-03,3,10,9,,\n"
        func costs(_ mode: CSVPriceColumnMode) throws -> ([Decimal], [CSVParseError]) {
            let result = try CSVEngine.importFuelCSV(text, preset: .fuelly, priceColumnMode: mode)
            return (result.rows.map(\.totalCost), result.rowErrors)
        }
        XCTAssertTrue(try costs(.unitPrice) == ([35, 20, 90], []))
        XCTAssertTrue(try costs(.totalCost) == ([35, 20, 9], []))
        XCTAssertTrue(try costs(.requireExplicit) == ([35, 20], [CSVParseError(line: 4, message: "Missing total cost.")]))
    }

    func testRoadTripTankFlagsAndUnitPrice() throws {
        let result = try CSVEngine.importFuelCSV("""
        Date,Odometer,Fill Amount,Price Per Unit,Full Tank,Partial Tank,Reset
        2025-01-01,100,10,$3.50,Yes,No,No
        2025-01-02,200,10.123,3.499,No,Yes,Yes
        2025-01-03,300,10,3,,Yes,
        2025-01-04,400,10,3,No,,
        2025-01-05,500,10,3,Yes,Yes,No
        2025-01-06,600,10,3,No,No,No
        """, preset: .roadTrip)
        XCTAssertEqual(result.rows.map(\.totalCost), [35, Decimal(string: "35.42")!, 30, 30])
        XCTAssertEqual(result.rows.map(\.isFull), [true, false, false, false])
        XCTAssertEqual(result.rows.map(\.missedPrevious), [false, true, false, false])
        XCTAssertEqual(result.rowErrors, [6, 7].map {
            CSVParseError(line: $0, message: "Conflicting full and partial fill values.")
        })
    }

    func testRoadTripPreset() throws {
        let row = try importOne("""
        Odometer (mi),Date,Fill Amount,Total Cost,Partial,Missed,Note,Receipt
        "12,345.6",03/04/2025,40.5,"$1,234.56",Partial,No,café €,
        """, .roadTrip)
        XCTAssertEqual(row, CSVFuelRow(
            date: day(2025, 3, 4), odometer: 12_345.6, quantity: 40.5, totalCost: Decimal(string: "1234.56")!,
            isFull: false, missedPrevious: false, notes: "café €"
        ))
    }

    func testGenericPresetAndDefaults() throws {
        let row = try importOne("DATE,Odometer,kWh,Total Cost\n2025-03-04T10:30:00-05:00,5,42.5,0\n", .generic)
        XCTAssertEqual(row, CSVFuelRow(
            date: day(2025, 3, 4, hour: 15, minute: 30), odometer: 5, quantity: 42.5, totalCost: 0
        ))
        let flags = try importOne("date,odometer,quantity,cost,full,missed\n2025-03-04,5,1,1,No,YES\n", .generic)
        XCTAssertFalse(flags.isFull)
        XCTAssertTrue(flags.missedPrevious)
    }

    func testDateFormats() throws {
        let cases: [(String, Date?)] = [
            ("2025-03-04", day(2025, 3, 4)),
            ("03/04/2025", day(2025, 3, 4)),
            ("2024-02-29", day(2024, 2, 29)),
            ("2025-03-04T01:02:03Z", day(2025, 3, 4, hour: 1, minute: 2, second: 3)),
            ("2025-03-04 01:02", day(2025, 3, 4, hour: 1, minute: 2)),
            ("2025-03-04T00:00:00.5Z", day(2025, 3, 4).addingTimeInterval(0.5)),
            ("2025-03-04T00:00:00+0530", day(2025, 3, 3, hour: 18, minute: 30)),
            ("2025-02-29", nil),
            ("13/01/2025", nil),
            ("2025-03-04T25:00:00Z", nil),
            ("2025-03-04junk", nil),
            ("0025-03-04", nil),
            ("yesterday", nil),
        ]
        for (text, expected) in cases {
            let result = try CSVEngine.importFuelCSV(
                "date,odometer,quantity,cost\n\(text),1,1,1\n", preset: .generic
            )
            XCTAssertEqual(result.rows.first?.date, expected, text)
            XCTAssertEqual(result.rowErrors.map(\.line), expected == nil ? [2] : [], text)
        }
    }

    func testDatesWithoutAnOffsetUseTheGivenTimeZone() throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let cases: [(String, TimeZone, Date)] = [
            // A date alone is noon on that local day, on both sides of UTC and of the new year.
            ("2026-01-01", newYork, day(2026, 1, 1, hour: 17)),
            ("2026-01-01", tokyo, day(2026, 1, 1, hour: 3)),
            ("01/01/2026", tokyo, day(2026, 1, 1, hour: 3)),
            ("12/31/25", newYork, day(2025, 12, 31, hour: 17)),
            ("2026-01-01", .gmt, day(2026, 1, 1)),
            ("2025-03-04 01:02", newYork, day(2025, 3, 4, hour: 6, minute: 2)),
            ("2025-03-04 01:02", tokyo, day(2025, 3, 3, hour: 16, minute: 2)),
            ("2025-07-04 01:02", newYork, day(2025, 7, 4, hour: 5, minute: 2)),
            // Daylight saving skips 2:30 on this day, so the clock had moved on to 3:30.
            ("2025-03-09 02:30", newYork, day(2025, 3, 9, hour: 7, minute: 30)),
        ]
        for (text, zone, expected) in cases {
            let row = try importOne("date,odometer,quantity,cost\n\(text),1,1,1\n", .generic, zone: zone)
            XCTAssertEqual(row.date, expected, "\(text) \(zone.identifier)")
            guard !text.contains(":") else { continue }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let local = calendar.dateComponents([.year, .month, .day], from: row.date)
            XCTAssertEqual(
                [local.year, local.month, local.day], text.hasPrefix("12") ? [2025, 12, 31] : [2026, 1, 1], text
            )
        }
        for (text, expected) in [
            ("2026-01-01T00:00:00Z", day(2026, 1, 1)), ("2026-01-01T00:00:00-05:00", day(2026, 1, 1, hour: 5)),
            ("2026-01-01T00:00:00+0530", day(2025, 12, 31, hour: 18, minute: 30)),
        ] {
            for zone in [newYork, tokyo, .gmt] {
                let row = try importOne("date,odometer,quantity,cost\n\(text),1,1,1\n", .generic, zone: zone)
                XCTAssertEqual(row.date, expected, "\(text) \(zone.identifier)")
            }
        }
    }

    func testExportWithTimesReadsBackExactlyInAnyTimeZone() throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // 7 p.m. on New Year's Eve in New York is midnight UTC on New Year's Day.
        let row = CSVFuelRow(date: day(2026, 1, 1), odometer: 1, quantity: 1, totalCost: 1)
        let csv = CSVEngine.exportFuelCSV([row], alwaysIncludesTime: true)
        XCTAssertTrue(csv.contains("2026-01-01T00:00:00Z"))
        XCTAssertEqual(try importOne(csv, .generic, zone: newYork), row)
    }

    func testBadRowsReportExactLinesAndKeepGoodRows() throws {
        let result = try CSVEngine.importFuelCSV("""
        date,odometer,quantity,total_cost,is_full,notes
        2025-01-01,100,10,30,true,"two
        lines"
        2025-01-02,abc,10,30,true,
        2025-01-03,300,nan,30,true,
        2025-01-04,400,0,30,true,
        2025-01-05,500,10,12abc,true,

        2025-01-06,600,10,,true,
        ,700,10,30,true,
        ,,,,,
        2025-01-07,800,10,30,maybe,
        2025-01-08,900,10,30,true,cut, short
        2025-01-09,-1,10,30,true,
        2025-01-10,1000,"10,123",30,true,
        2025-01-11,1100
        2025-01-12,1200,10,30,true,ok
        """, preset: .generic)
        XCTAssertEqual(result.rows.map(\.odometer), [100, 1_200])
        XCTAssertEqual(result.rows.first?.notes, "two\nlines")
        XCTAssertEqual(result.rowErrors.map(\.line), [4, 5, 6, 7, 9, 10, 12, 13, 14, 15, 16])
    }

    func testMissingHeaderOrColumnThrows() {
        for (text, line) in [("", 1), ("\ndate,odometer,quantity\n2025-01-01,1,1\n", 2)] {
            for preset in CSVImportPreset.allCases {
                XCTAssertThrowsError(try CSVEngine.importFuelCSV(text, preset: preset)) { error in
                    XCTAssertEqual((error as? CSVParseError)?.line, line)
                }
            }
        }
    }

    func testCostKeepsDecimalPrecision() throws {
        let row = try importOne("date,odometer,quantity,cost\n2025-01-01,1,1,$ 12345678901234567.89\n", .generic)
        XCTAssertEqual(row.totalCost, Decimal(string: "12345678901234567.89")!)
    }

    func testExportImportRoundTripIsLossless() throws {
        let notes = [
            "", "café, €5 \"deal\"", "line one\r\nline two\nthree\rfour", "=HYPERLINK(\"x\")", "'=quoted",
            "''-5", "'plain", "-5", "'-5", "- dash", "  padded  ", "\ttab", "🚗", " =1+1", "' =1+1", "\nplain",
            "\u{FEFF}=1+1", "\u{000B}=1+1", "\"\u{0301}",
        ]
        let rows = notes.enumerated().map { index, note in
            CSVFuelRow(
                date: Date(timeIntervalSinceReferenceDate: 780_000_000.123456 + Double(index) * 86_399.987654321),
                odometer: 100_000.1 + Double(index),
                quantity: 10.123 / Double(index + 1),
                totalCost: Decimal(string: "35.429")! * Decimal(index),
                isFull: index.isMultiple(of: 2),
                missedPrevious: index.isMultiple(of: 3),
                notes: note,
                receiptFilename: index.isMultiple(of: 2) ? "-receipt_\(index).jpg" : nil
            )
        } + [CSVFuelRow(date: day(2025, 1, 1), odometer: 0, quantity: 1e-7, totalCost: 0)]

        let result = try CSVEngine.importFuelCSV(CSVEngine.exportFuelCSV(rows), preset: .generic)
        XCTAssertEqual(result.rowErrors, [])
        XCTAssertEqual(result.rows, rows)
    }

    func testExportFormat() {
        let csv = CSVEngine.exportFuelCSV([
            CSVFuelRow(
                date: day(2025, 1, 2), odometer: 12_345, quantity: 10.5,
                totalCost: Decimal(string: "35.42")!, notes: "=1", receiptFilename: "a.jpg"
            ),
        ])
        XCTAssertEqual(
            csv,
            "date,odometer,quantity,total_cost,is_full,missed_previous,notes,receipt_filename\r\n"
                + "2025-01-02,12345,10.5,35.42,true,false,'=1,a.jpg\r\n"
        )
    }

    func testOtherPresetsKeepLeadingApostrophe() throws {
        let row = try importOne("date,odometer,gallons,price,notes\n2025-01-01,1,1,1,'=x\n", .fuelly, price: .totalCost)
        XCTAssertEqual(row.notes, "'=x")
    }

    func testFormulaPrefixIsStrippedOnlyFromGlovebookExports() throws {
        for note in ["'-5", "'=1+1"] {
            let thirdParty = "date,odometer,quantity,total_cost,notes\n2025-01-01,1,1,1,\(note)\n"
            XCTAssertEqual(try importOne(thirdParty, .generic).notes, note)
        }
        let thirdParty = "date,odometer,quantity,total_cost,notes\n2025-01-01,1,1,1,'=1+1\n"
        XCTAssertEqual(try importOne(thirdParty, .generic, strip: true).notes, "=1+1")

        let source = CSVFuelRow(date: day(2025, 1, 1), odometer: 1, quantity: 1, totalCost: 1, notes: "=1+1")
        let export = CSVEngine.exportFuelCSV([source])
        XCTAssertEqual(try importOne(export, .generic), source)
        XCTAssertEqual(try importOne(export, .generic, strip: false).notes, "'=1+1")
    }

    func testInvalidReceiptFilenamesAreRowErrors() throws {
        for name in ["../../etc/passwd", "sub/a.jpg", "sub\\a.jpg", "a\0.jpg", "a.png"] {
            for preset in CSVImportPreset.allCases {
                let result = try CSVEngine.importFuelCSV(
                    "date,odometer,gallons,cost,receipt\n2025-01-01,1,1,1,\(name)\n2025-01-02,2,1,1, ok.jpg \n",
                    preset: preset
                )
                XCTAssertEqual(result.rows.map(\.receiptFilename), ["ok.jpg"])
                XCTAssertEqual(result.rowErrors, [CSVParseError(line: 2, message: "Invalid receipt filename: \(name).")])
            }
        }
    }

    func testStagedCSVPreviewCountsDuplicatesLineErrorsAndPrioritizesAmbiguousSlashDates() throws {
        let existing = [
            FuelEntrySnapshot(
                recordID: UUID(),
                vehicleID: UUID(),
                date: day(2026, 1, 10),
                odometer: 10_000,
                quantity: 10,
                totalCost: 35,
                notes: "existing",
                createdAt: day(2026, 1, 10),
                updatedAt: day(2026, 1, 10)
            ),
        ]
        let csv = """
        date,odometer,quantity,total_cost,notes
        2026-01-10,10000,10,35,existing
        2026-01-15,10300,9.5,33.25,iso
        01/25/2026,10600,10.2,35.70,unambiguous slash

        03/04/2026,10900,10.0,34.00,ambiguous march fourth
        2026-03-10,not_a_number,10,35,bad odometer
        05/06/2026,11200,9.8,34.30,ambiguous may sixth
        2026-06-01,11500,0,30,zero quantity
        """

        let staged = try CSVStagingEvaluation(
            text: csv,
            preset: .generic,
            priceMode: .requireExplicit,
            existing: existing,
            timeZone: .gmt,
            maxDateSamples: 3
        )

        XCTAssertEqual(staged.duplicateCount, 1)
        XCTAssertEqual(staged.validRows.map(\.odometer), [10_300, 10_600, 10_900, 11_200])
        XCTAssertEqual(staged.rowErrors.map(\.line), [7, 9])

        // With `maxDateSamples: 3`, both ambiguous MM/dd slash dates (lines 6 & 8) are prioritized alongside line 3.
        XCTAssertEqual(staged.dateSamples.map(\.line), [3, 6, 8])
        XCTAssertEqual(staged.dateSamples.map(\.rawText), ["2026-01-15", "03/04/2026", "05/06/2026"])
        XCTAssertEqual(staged.dateSamples.map(\.isAmbiguousSlashDate), [false, true, true])
        XCTAssertEqual(staged.dateSamples[1].parsedDate, day(2026, 3, 4))
    }

    func testLoadedCSVSourceClearsAtomicallyOnUnreadableFollowupAndNeverMixesFilenames() {
        // Regression test for P2-1: loading file A followed by an unreadable or oversized file B (rawText == nil)
        // must clear both text and filename atomically so re-staging can never label A's rows with B's name.
        let fileAText = "date,odometer,quantity,total_cost\n2026-01-15,10300,9.5,33.25\n"
        var source = LoadedCSVSource.resolve(previous: nil, rawText: fileAText, filename: "car-a.csv")
        XCTAssertEqual(source, LoadedCSVSource(text: fileAText, filename: "car-a.csv"))

        // Cancelling the file picker keeps file A intact.
        source = LoadedCSVSource.resolve(previous: source, cancelled: true, rawText: nil, filename: nil)
        XCTAssertEqual(source, LoadedCSVSource(text: fileAText, filename: "car-a.csv"))

        // Picking unreadable / >16 MB file B yields rawText == nil and filename == "car-b.csv": clears BOTH.
        source = LoadedCSVSource.resolve(previous: source, rawText: nil, filename: "car-b.csv")
        XCTAssertNil(source)

        // Half-populated inputs also fail closed to nil.
        XCTAssertNil(LoadedCSVSource.resolve(previous: LoadedCSVSource(text: fileAText, filename: "car-a.csv"), rawText: fileAText, filename: nil))

        // A readable file C whose header needs a price-mode choice updates BOTH text and filename together.
        let fileCText = "date,odometer,gallons,price\n2026-02-01,10600,10.0,3.50\n"
        source = LoadedCSVSource.resolve(previous: source, rawText: fileCText, filename: "car-c.csv")
        XCTAssertEqual(source, LoadedCSVSource(text: fileCText, filename: "car-c.csv"))
    }
}

// MARK: - Review prompt

final class ReviewPromptPolicyTests: XCTestCase {
    private func decide(
        entries: Int = 0, binders: Int = 0, debug: Bool = false, testFlight: Bool = false,
        prompted: Bool = false, succeeded: Bool = true
    ) -> ReviewPromptDecision {
        ReviewPromptPolicy.evaluate(ReviewPromptContext(
            loggedEntryCount: entries, exportedBinderCount: binders, isDebugBuild: debug,
            isTestFlightOrProvisioned: testFlight, hasPromptedBefore: prompted,
            justCompletedWithoutError: succeeded
        ))
    }

    func testBothWinTriggers() {
        XCTAssertEqual(decide(entries: 5), .requestReview)
        XCTAssertEqual(decide(entries: 250), .requestReview)
        XCTAssertEqual(decide(binders: 1), .requestReview)
    }

    func testBelowThreshold() {
        XCTAssertEqual(decide(), .suppressThresholdNotMet)
        XCTAssertEqual(decide(entries: 4), .suppressThresholdNotMet)
    }

    func testEverySuppressionReason() {
        XCTAssertEqual(decide(entries: 5, debug: true), .suppressDebug)
        XCTAssertEqual(decide(entries: 5, testFlight: true), .suppressTestFlight)
        XCTAssertEqual(decide(entries: 5, prompted: true), .suppressAlreadyPrompted)
        XCTAssertEqual(decide(entries: 5, succeeded: false), .suppressAfterErrorOrCancel)
    }

    func testSuppressionOrder() {
        XCTAssertEqual(decide(debug: true, testFlight: true, prompted: true, succeeded: false), .suppressDebug)
        XCTAssertEqual(decide(testFlight: true, prompted: true, succeeded: false), .suppressTestFlight)
        XCTAssertEqual(decide(prompted: true, succeeded: false), .suppressAlreadyPrompted)
        XCTAssertEqual(decide(succeeded: false), .suppressAfterErrorOrCancel)
    }
}
