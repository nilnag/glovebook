import CoreGraphics
import CoreText
import Foundation
import GlovebookCore
import ImageIO

public struct ResaleBinderOptions: Sendable, Equatable {
    public var includeVIN, includeLicensePlate: Bool
    /// Photos are not redacted, and an invoice often shows the VIN, plate, name, or address in print.
    public var includeReceiptThumbnails: Bool
    public var currencyCode: String
    /// Off leaves out every cost the app adds. Amounts the owner typed into names or notes still show.
    public var includeCosts: Bool = true

    public init(
        includeVIN: Bool = false, includeLicensePlate: Bool = false, includeReceiptThumbnails: Bool = false,
        currencyCode: String = "USD", includeCosts: Bool = true
    ) {
        (self.includeVIN, self.includeLicensePlate) = (includeVIN, includeLicensePlate)
        (self.includeReceiptThumbnails, self.currencyCode) = (includeReceiptThumbnails, currencyCode)
        self.includeCosts = includeCosts
    }
}

public struct ResaleBinderInput: Sendable, Equatable {
    public let vehicle: VehicleSnapshot
    public let fuelEntries: [FuelEntrySnapshot]
    public let serviceEntries: [ServiceEntrySnapshot]
    public let maintenanceRules: [MaintenanceRuleSnapshot]
    /// JPEG bytes keyed by bare receipt filename.
    public let receiptBlobs: [String: Data]
    public let generatedAt: Date
    public let reminderThresholds: ReminderThresholds

    public init(
        vehicle: VehicleSnapshot, fuelEntries: [FuelEntrySnapshot] = [],
        serviceEntries: [ServiceEntrySnapshot] = [], maintenanceRules: [MaintenanceRuleSnapshot] = [],
        receiptBlobs: [String: Data] = [:], generatedAt: Date = Date(),
        reminderThresholds: ReminderThresholds = ReminderThresholds()
    ) {
        (self.vehicle, self.fuelEntries, self.serviceEntries) = (vehicle, fuelEntries, serviceEntries)
        (self.maintenanceRules, self.receiptBlobs, self.generatedAt) = (maintenanceRules, receiptBlobs, generatedAt)
        self.reminderThresholds = reminderThresholds
    }
}

public enum ResaleBinderError: Error, Sendable, Equatable {
    case unsupportedUnits(String)
    case cannotCreateDocument
}

/// Draws the service history a seller hands to a buyer, as a US Letter PDF with selectable text.
public enum ResaleBinderPDFRenderer: Sendable {
    /// Records that belong to other vehicles are left out.
    public static func render(
        input: ResaleBinderInput, options: ResaleBinderOptions = ResaleBinderOptions()
    ) throws -> Data {
        guard let units = UnitPreset(rawValue: input.vehicle.unitPresetRaw) else {
            throw ResaleBinderError.unsupportedUnits(input.vehicle.unitPresetRaw)
        }
        let canvas = try BinderCanvas(generatedOn: BinderFormat.date(input.generatedAt))
        BinderComposer(input: input, options: options, units: units, canvas: canvas).compose()
        return canvas.finish()
    }

    /// A name for the exported file, without an extension. The owner may have typed the VIN or plate into the
    /// vehicle name, so the name is used only when both are shown.
    public static func safeFilename(for vehicle: VehicleSnapshot, options: ResaleBinderOptions) -> String {
        let fallback = "Vehicle Service Binder"
        guard options.includeVIN, options.includeLicensePlate else { return fallback }
        let forbidden = CharacterSet(charactersIn: #"/\:*?"<>|"#).union(.controlCharacters).union(.newlines)
        var name = vehicle.name.components(separatedBy: forbidden).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // Leading dots hide a file, and most disks allow 255 bytes for a name.
        name = String(name.drop { $0 == "." || $0 == " " })
        while name.utf8.count > 180 { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? fallback : "\(name) Service Binder"
    }
}

/// Removes a hidden VIN or plate from text the owner typed, such as a service note that repeats it.
private struct BinderRedactor {
    private let expressions: [NSRegularExpression]

    init(hidingVIN vin: String?, licensePlate: String?) {
        let (vin, plate) = (Self.lettersAndDigits(vin), Self.lettersAndDigits(licensePlate))
        // A very short plate must stand alone, or it would also match inside ordinary words.
        var hidden = [vin, plate].map { ($0, $0.count < 5) }
        // Repair shops often write only the last 8 characters of a VIN.
        if vin.count == 17, vin.allSatisfy(\.isASCII) { hidden.append((Array(vin.suffix(8)), true)) }
        expressions = hidden.compactMap { characters, standsAlone in
            guard !characters.isEmpty else { return nil }
            // Spaces and dashes may be typed differently each time, so allow any number between two characters.
            let body = characters.map { NSRegularExpression.escapedPattern(for: String($0)) }
                .joined(separator: #"[^\p{L}\p{N}]*"#)
            let pattern = standsAlone ? #"(?<![\p{L}\p{N}])\#(body)(?![\p{L}\p{N}])"# : body
            return try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        }
    }

    private static func lettersAndDigits(_ value: String?) -> [Character] {
        Array((value ?? "").filter { $0.isLetter || $0.isNumber })
    }

    func clean(_ text: String) -> String {
        expressions.reduce(text) {
            $1.stringByReplacingMatches(in: $0, range: NSRange(location: 0, length: $0.utf16.count), withTemplate: "[hidden]")
        }
    }
}

private enum BinderFormat {
    private static let locale = Locale(identifier: "en_US")

    static func date(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
    }

    static func number(_ value: Double, digits: Int = 1) -> String {
        value.isFinite ? value.formatted(.number.precision(.fractionLength(0...digits)).locale(locale)) : "—"
    }
}

/// Decides what goes in the binder and in which order. `BinderCanvas` does the drawing.
private struct BinderComposer {
    private let input: ResaleBinderInput
    private let options: ResaleBinderOptions
    private let units: UnitPreset
    private let canvas: BinderCanvas
    private let redactor: BinderRedactor
    private let fuel: [FuelEntrySnapshot]
    private let services: [ServiceEntrySnapshot]

    init(input: ResaleBinderInput, options: ResaleBinderOptions, units: UnitPreset, canvas: BinderCanvas) {
        (self.input, self.options, self.units, self.canvas) = (input, options, units, canvas)
        let (vehicle, specs) = (input.vehicle, input.vehicle.specs)
        redactor = BinderRedactor(
            hidingVIN: options.includeVIN ? nil : specs.vin,
            licensePlate: options.includeLicensePlate ? nil : specs.licensePlate
        )
        fuel = input.fuelEntries.filter { $0.vehicleID == vehicle.recordID }
        services = input.serviceEntries.filter { $0.vehicleID == vehicle.recordID }.sorted {
            ($0.date, $0.createdAt, $0.recordID.uuidString) < ($1.date, $1.createdAt, $1.recordID.uuidString)
        }
    }

    func compose() {
        vehicleSummary()
        gloveboxSpecs()
        if !fuel.isEmpty {
            canvas.section(units.isBEV ? "Charging summary" : "Fuel summary")
            canvas.facts(energyFacts())
        }
        maintenanceStatus()
        serviceHistory()
    }

    private func vehicleSummary() {
        let vehicle = input.vehicle
        canvas.text(owner(vehicle.name) ?? "Vehicle", style: .title)
        let description = joined([vehicle.year.map { String($0) }, owner(vehicle.make), owner(vehicle.model)], by: " ")
        if let description { canvas.text(description, style: .subtitle) }
        canvas.space(8)
        canvas.facts([
            ("Powertrain", units.isBEV ? "Battery electric" : "Gas or diesel"),
            ("Latest odometer", latestOdometer.map(distance) ?? "Not recorded"),
            ("Service records", String(services.count)),
            ("Total service cost", cost(services.reduce(Decimal(0)) { $0 + $1.totalCost })),
            ("VIN", options.includeVIN ? trimmed(vehicle.specs.vin) : nil),
            ("License plate", options.includeLicensePlate ? trimmed(vehicle.specs.licensePlate) : nil),
        ])
    }

    private func gloveboxSpecs() {
        let specs = input.vehicle.specs
        let facts: [(String, String?)] = [
            ("Oil viscosity", owner(specs.oilViscosity)), ("Oil filter", owner(specs.oilFilterCode)),
            ("Front tire pressure", owner(specs.tirePSIFront)), ("Rear tire pressure", owner(specs.tirePSIRear)),
            ("Wiper sizes", owner(specs.wiperSizes)), ("Coolant", owner(specs.coolantNotes)),
            ("Bulbs", owner(specs.bulbNotes)), ("Notes", owner(specs.customNotes)),
        ]
        guard facts.contains(where: { $0.1 != nil }) else { return }
        canvas.section("Glovebox specs")
        canvas.facts(facts)
    }

    private func energyFacts() -> [(String, String?)] {
        let unit = units.distanceUnit.symbol
        guard let system = units.fuelUnitSystem else {
            let sessions = fuel.map {
                BEVChargeSession(
                    id: $0.recordID, date: $0.date, odometer: $0.odometer, kWhAdded: $0.quantity,
                    totalCost: $0.totalCost, startSoCPercent: $0.startSoCPercent, endSoCPercent: $0.endSoCPercent,
                    missedPrevious: $0.missedPrevious, rollbackApproved: $0.rollbackApproved, createdAt: $0.createdAt
                )
            }
            let summary = BEVCalculator.calculate(
                sessions: sessions, distanceUnit: units.distanceUnit, consumptionPer100: units.isConsumptionPer100
            )
            let average = summary.exactEfficiency.map(efficiency)
                ?? summary.approximateEfficiency.map { efficiency($0) + " (approximate)" }
            return [
                ("Charging sessions", String(fuel.count)), ("Average efficiency", average ?? "Not enough data"),
                ("Energy added", "\(BinderFormat.number(summary.totalKWh)) \(units.quantityUnit.symbol)"),
                ("Measured distance", distance(summary.totalValidDistance)),
                ("Total charging cost", cost(summary.totalChargingCost)),
                ("Charging cost per \(unit)", summary.costPerDistance.flatMap(cost)),
            ]
        }
        let entries = fuel.map {
            FuelFillEntry(
                id: $0.recordID, date: $0.date, odometer: $0.odometer,
                quantity: units.quantityInEfficiencyUnit($0.quantity), totalCost: $0.totalCost, isFull: $0.isFull,
                missedPrevious: $0.missedPrevious, rollbackApproved: $0.rollbackApproved, createdAt: $0.createdAt
            )
        }
        let summary = FuelCalculator.calculate(entries: entries, unitSystem: system)
        let costs = FuelCalculator.calculateCostSummary(entries: entries)
        return [
            ("Fill-ups", String(fuel.count)),
            ("Average efficiency", summary.weightedAverage.map(efficiency) ?? "Not enough data"),
            ("Measured distance", distance(summary.totalValidDistance)),
            ("Total fuel cost", cost(costs.totalSpend)), ("Fuel cost per \(unit)", costs.costPerDistance.flatMap(cost)),
        ]
    }

    private func maintenanceStatus() {
        let rules = input.maintenanceRules.filter { $0.vehicleID == input.vehicle.recordID }
            .sorted { ($0.title, $0.recordID.uuidString) < ($1.title, $1.recordID.uuidString) }
        guard !rules.isEmpty else { return }
        canvas.section("Maintenance schedule")
        canvas.table([
            .init(title: "Item", width: 155), .init(title: "Interval", x: 165, width: 135),
            .init(title: "Next due", x: 310, width: 145), .init(title: "Status", x: 460, width: 56, alignment: .right),
        ], rows: rules) { rule in
            let schedule = MaintenanceRuleInput(
                id: rule.recordID, title: rule.title, intervalMonths: rule.intervalMonths,
                intervalDistance: rule.intervalDistance, lastServiceDate: rule.lastServiceDate,
                lastServiceOdometer: rule.lastServiceOdometer
            )
            let result = MaintenanceReminderEvaluator.evaluate(
                schedule, currentDate: input.generatedAt, currentOdometer: latestOdometer,
                usesKilometers: units.distanceUnit == .kilometers, thresholds: input.reminderThresholds
            )
            let months = rule.intervalMonths.map { $0 == 1 ? "1 month" : "\($0) months" }
            let interval = joined([months, rule.intervalDistance.map(distance)], by: " or ")
            let dates = [result.nextDueDate.map(BinderFormat.date), result.nextDueOdometer.map(distance)]
            let due = joined(dates, by: " or ")
            canvas.tableRow([
                (owner(rule.title) ?? "Untitled", .strong), (interval ?? "—", .body), (due ?? "—", .body),
                due == nil ? ("—", .body) : label(for: result.status),
            ])
            canvas.rule()
        }
    }

    private func label(for status: ReminderStatus) -> (String, BinderCanvas.Style) {
        status == .ok ? ("OK", .positive) : (status == .soon ? "Due soon" : status.rawValue.capitalized, .accent)
    }

    private func serviceHistory() {
        canvas.section("Service history", minimumHeight: services.first?.receiptFilename == nil ? 160 : 350)
        guard !services.isEmpty else { return canvas.text("No service records yet.", style: .body) }
        // Without a cost column, the service column takes its space.
        let serviceWidth: CGFloat = options.includeCosts ? 262 : 350
        var columns: [BinderCanvas.Column] = [
            .init(title: "Date", width: 78), .init(title: "Odometer", x: 84, width: 76),
            .init(title: "Service", x: 166, width: serviceWidth),
        ]
        if options.includeCosts { columns.append(.init(title: "Cost", x: 434, width: 82, alignment: .right)) }
        canvas.table(columns, rows: services) { entry in
            // Keeps an entry on one page with its details and photo, unless its notes are very long.
            canvas.reserve(options.includeReceiptThumbnails && entry.receiptFilename != nil ? 280 : 90)
            var cells: [(String, BinderCanvas.Style)] = [
                (BinderFormat.date(entry.date), .body), (entry.odometer.map(distance) ?? "—", .body),
                (owner(entry.title) ?? categoryName(entry.category), .strong),
            ]
            if let total = cost(entry.totalCost) { cells.append((total, .strong)) }
            canvas.tableRow(cells)
            canvas.text(details(of: entry), style: .detail, x: 166, width: serviceWidth)
            // Opening and shrinking photos uses a lot of memory, so release it after each one.
            autoreleasepool { receiptThumbnail(for: entry) }
            canvas.rule()
        }
    }

    private func details(of entry: ServiceEntrySnapshot) -> String {
        let hasSplitCost = options.includeCosts && (entry.partsCost > 0 || entry.laborCost > 0)
        return joined([
            joined([categoryName(entry.category), entry.isDIY ? "Done by owner" : owner(entry.shopName)], by: " · "),
            hasSplitCost ? "Parts \(money(entry.partsCost)) · Labor \(money(entry.laborCost))" : nil,
            owner(entry.notes),
        ], by: "\n") ?? ""
    }

    private func receiptThumbnail(for entry: ServiceEntrySnapshot) {
        guard options.includeReceiptThumbnails, let name = entry.receiptFilename else { return }
        // Cleaned again here, because a restored backup may hold images this app did not process.
        let receipt = input.receiptBlobs[name].flatMap {
            try? ReceiptImageProcessor.sanitizeAndCompress($0, maxLongEdge: 900, targetMaxBytes: 120 * 1024)
        }
        if let receipt, canvas.image(receipt, x: 166, maximumSize: CGSize(width: 200, height: 180)) { return }
        canvas.text("Receipt image not available.", style: .detail, x: 166, width: 262)
    }

    private var latestOdometer: Double? {
        LatestOdometer.reading(vehicle: input.vehicle, fuel: fuel, services: services)
    }

    /// Text the owner typed, with hidden values removed. Nil when nothing is left to show.
    private func owner(_ text: String?) -> String? { trimmed(text).map(redactor.clean) }

    private func trimmed(_ text: String?) -> String? {
        let result = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    /// Skips missing parts. Nil when every part is missing.
    private func joined(_ parts: [String?], by separator: String) -> String? {
        trimmed(parts.compactMap { $0 }.joined(separator: separator))
    }
    /// Nil when costs are hidden, so the row that would hold it is left out.
    private func cost(_ value: Decimal) -> String? { options.includeCosts ? money(value) : nil }
    private func money(_ value: Decimal) -> String {
        UnitConversions.formatCurrencyHalfUp(value, currencyCode: options.currencyCode)
    }
    private func distance(_ value: Double) -> String {
        "\(BinderFormat.number(value)) \(units.distanceUnit.symbol)"
    }
    private func efficiency(_ value: Double) -> String {
        "\(BinderFormat.number(value, digits: 2)) \(units.efficiencyUnitSymbol)"
    }
    private func categoryName(_ category: ServiceCategory) -> String {
        category == .oilChange ? "Oil change" : category.rawValue.capitalized
    }
}

/// A small page-layout helper. `cursor` moves down from the top; a new page starts whenever content does not fit.
private final class BinderCanvas {
    enum Style { case title, subtitle, section, body, strong, detail, positive, accent, banner }

    struct Column {
        var title = "", x: CGFloat = 0, width: CGFloat, alignment = CTTextAlignment.left
    }

    private static let page = CGRect(x: 0, y: 0, width: 612, height: 792)
    private static let (margin, contentWidth, top, bottom): (CGFloat, CGFloat, CGFloat, CGFloat) = (48, 516, 716, 60)

    private let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private let slate = CGColor(srgbRed: 0.16, green: 0.20, blue: 0.25, alpha: 1)
    private let muted = CGColor(srgbRed: 0.36, green: 0.40, blue: 0.45, alpha: 1)
    private let brass = CGColor(srgbRed: 0.55, green: 0.38, blue: 0.10, alpha: 1)
    private let pine = CGColor(srgbRed: 0.10, green: 0.36, blue: 0.28, alpha: 1)
    private let hairline = CGColor(srgbRed: 0.82, green: 0.84, blue: 0.86, alpha: 1)

    private let output = NSMutableData()
    private let context: CGContext
    private let generatedOn: String
    private var (cursor, pageNumber) = (BinderCanvas.top, 0)
    private var columns: [Column] = []

    init(generatedOn: String) throws {
        var mediaBox = Self.page
        // Fixed text only: vehicle details never go into the file's properties.
        let info = [kCGPDFContextTitle: "Vehicle Service Binder", kCGPDFContextCreator: "Glovebook"] as CFDictionary
        guard let consumer = CGDataConsumer(data: output),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, info)
        else { throw ResaleBinderError.cannotCreateDocument }
        (self.context, self.generatedOn) = (context, generatedOn)
        startPage()
    }

    func finish() -> Data {
        context.endPDFPage()
        context.closePDF()
        return output as Data
    }

    func space(_ height: CGFloat) { cursor -= height }
    func reserve(_ height: CGFloat) { if cursor - Self.bottom < height { newPage() } }
    func tableRow(_ cells: [(String, Style)]) { row(zip(cells, columns).map { ($0.0, $0.1, $1) }) }

    func section(_ title: String, minimumHeight: CGFloat = 90) {
        if cursor - Self.bottom < minimumHeight { newPage() } else { space(16) }
        text(title, style: .section)
        fill(CGRect(x: Self.margin, y: cursor - 1, width: 36, height: 2), brass)
        space(9)
    }

    func text(_ string: String, style: Style, x: CGFloat = 0, width: CGFloat = contentWidth) {
        row([(string, style, Column(x: x, width: width))])
    }

    /// Label and value pairs, one per line. Pairs without a value are left out.
    func facts(_ facts: [(String, String?)]) {
        for case let (label, value?) in facts {
            row([(label, .detail, Column(width: 150)), (value, .body, Column(x: 160, width: 356))])
            space(3)
        }
    }

    /// Draws a header that repeats on every page the rows reach.
    func table<Row>(_ columns: [Column], rows: [Row], draw: (Row) -> Void) {
        self.columns = columns
        tableHeader()
        rows.forEach(draw)
        self.columns = []
    }

    func rule() {
        fill(CGRect(x: Self.margin, y: cursor - 4, width: Self.contentWidth, height: 0.5), hairline)
        space(10)
    }

    /// Returns false if the image cannot be drawn.
    func image(_ receipt: ProcessedReceipt, x: CGFloat, maximumSize: CGSize) -> Bool {
        guard let source = CGImageSourceCreateWithData(receipt.jpegData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return false }
        let (width, height) = (CGFloat(receipt.pixelWidth), CGFloat(receipt.pixelHeight))
        let scale = min(maximumSize.width / width, maximumSize.height / height)
        let size = CGSize(width: width * scale, height: height * scale)
        reserve(size.height + 6)
        space(size.height + 6)
        context.draw(image, in: CGRect(x: Self.margin + x, y: cursor, width: size.width, height: size.height))
        return true
    }

    // MARK: Layout

    /// Text that may be partly drawn, with the rest waiting for the next page.
    private struct Flow {
        let setter: CTFramesetter
        let length: Int
        let column: Column
        var start = 0

        var height: CGFloat {
            let (rest, limit) = (CFRange(location: start, length: 0), CGSize(width: column.width, height: 1e7))
            return CTFramesetterSuggestFrameSizeWithConstraints(setter, rest, nil, limit, nil).height.rounded(.up) + 2
        }
    }

    /// Draws cells side by side. A cell too tall for the page continues on the next one, so no text is lost.
    private func row(_ cells: [(text: String, style: Style, column: Column)]) {
        var pending = cells.filter { !$0.text.isEmpty }.map { cell in
            let string = attributed(cell.text, style: cell.style, alignment: cell.column.alignment)
            let setter = CTFramesetterCreateWithAttributedString(string)
            return Flow(setter: setter, length: CFAttributedStringGetLength(string), column: cell.column)
        }
        let (needed, available) = (pending.map(\.height).max() ?? 0, cursor - Self.bottom)
        if needed > available, needed <= Self.top - Self.bottom - 40 || available < 60 { newPage() }
        while !pending.isEmpty {
            let available = cursor - Self.bottom
            var (used, hasProgress) = (CGFloat(0), false)
            for (index, flow) in pending.enumerated() {
                let height = min(flow.height, available)
                let (x, width) = (Self.margin + flow.column.x, flow.column.width)
                let box = CGPath(rect: CGRect(x: x, y: cursor - height, width: width, height: height), transform: nil)
                let frame = CTFramesetterCreateFrame(flow.setter, CFRange(location: flow.start, length: 0), box, nil)
                CTFrameDraw(frame, context)
                let drawn = CTFrameGetVisibleStringRange(frame).length
                pending[index].start += drawn
                (used, hasProgress) = (max(used, height), hasProgress || drawn > 0)
            }
            space(used)
            pending.removeAll { $0.start >= $0.length }
            guard !pending.isEmpty, hasProgress else { return }
            newPage()
        }
    }

    private func newPage() {
        context.endPDFPage()
        startPage()
        tableHeader()
    }

    private func startPage() {
        context.beginPDFPage(nil)
        pageNumber += 1
        fill(CGRect(x: 0, y: Self.page.height - 44, width: Self.page.width, height: 44), slate)
        fill(CGRect(x: 0, y: Self.page.height - 47, width: Self.page.width, height: 3), brass)
        line("Vehicle Service Binder", style: .banner, y: Self.page.height - 28)
        line("Prepared \(generatedOn)", style: .banner, y: Self.page.height - 28, isTrailing: true)
        fill(CGRect(x: Self.margin, y: 44, width: Self.contentWidth, height: 0.5), hairline)
        line("Made with Glovebook from the owner's records", style: .detail, y: 30)
        line("Page \(pageNumber)", style: .detail, y: 30, isTrailing: true)
        cursor = Self.top
    }

    private func tableHeader() {
        guard !columns.isEmpty else { return }
        let header = columns
        columns = [] // A page break while drawing the header must not draw it twice.
        row(header.map { ($0.title, .detail, $0) })
        columns = header
        rule()
    }

    private func line(_ string: String, style: Style, y: CGFloat, isTrailing: Bool = false) {
        let line = CTLineCreateWithAttributedString(attributed(string, style: style, alignment: .left))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        context.textPosition = CGPoint(x: isTrailing ? Self.page.width - Self.margin - width : Self.margin, y: y)
        CTLineDraw(line, context)
    }

    private func fill(_ rect: CGRect, _ color: CGColor) {
        context.setFillColor(color)
        context.fill(rect)
    }

    private func attributed(_ string: String, style: Style, alignment: CTTextAlignment) -> CFAttributedString {
        let (size, bold, color): (CGFloat, Bool, CGColor) = switch style {
        case .title: (22, true, slate)
        case .subtitle: (13, false, muted)
        case .section: (14, true, pine)
        case .body: (10, false, slate)
        case .strong: (10, true, slate)
        case .detail: (9, false, muted)
        case .positive: (10, true, pine)
        case .accent: (10, true, brass)
        case .banner: (9, true, white)
        }
        let paragraph = withUnsafePointer(to: alignment) { pointer in
            let size = MemoryLayout<CTTextAlignment>.size
            return CTParagraphStyleCreate([.init(spec: .alignment, valueSize: size, value: pointer)], 1)
        }
        let attributes = [
            kCTFontAttributeName: CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil),
            kCTForegroundColorAttributeName: color,
            kCTParagraphStyleAttributeName: paragraph,
        ] as CFDictionary
        return CFAttributedStringCreate(nil, string as CFString, attributes)
    }
}
