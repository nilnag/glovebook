import CoreGraphics
import GlovebookCore
import GlovebookServices
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Binder preview

struct BinderPreviewSheet: View {
    @Environment(AppViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let vehicle: VehicleSnapshot

    /// Keeps the PDF with the choices it was made from, so a PDF that still shows a VIN can never be
    /// exported after the user turns the VIN off.
    private struct Rendered { let toggles: BinderToggles; let data: Data; let pageCount: Int }

    @State private var toggles = BinderToggles()
    @State private var rendered: Rendered?
    @State private var problem: String?
    @State private var diagnosticCode: String?
    @State private var isExporting = false
    @State private var showsLargePages = false

    /// Leaves out the vehicle name while anything is hidden, because owners often put a plate in it.
    private var filename: String {
        ResaleBinderPDFRenderer.safeFilename(for: vehicle, options: toggles.options(currencyCode: model.currencyCode))
    }

    private var current: Rendered? { rendered?.toggles == toggles ? rendered : nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Include VIN", isOn: $toggles.vin).frame(minHeight: 44)
                        Toggle("Include License Plate", isOn: $toggles.licensePlate).frame(minHeight: 44)
                        Text("Omitted by default when sharing with buyers.").font(.footnote).foregroundStyle(GarageTheme.muted)
                        Toggle("Include receipt photos", isOn: $toggles.receipts).frame(minHeight: 44)
                        Label {
                            Text("Receipt photos are not redacted and may show a printed VIN, license plate, name, or address from the paper invoice.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(GarageTheme.rust)
                    }
                    .garageCard()
                    pages
                }
                .padding(16)
                .readableContentWidth()
            }
            .background(GarageTheme.screenBackground)
            .navigationTitle("Resale Service Binder")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button { isExporting = true } label: { Label("Export PDF", systemImage: "square.and.arrow.up") }
                    .buttonStyle(FilledButtonStyle(fill: GarageTheme.jadeButton))
                    .disabled(current == nil)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.bar)
            }
        }
        .task(id: toggles) { await render() }
        .fileExporter(
            isPresented: $isExporting, document: current.map { PDFExportDocument(pdfData: $0.data) },
            contentType: .pdf, defaultFilename: filename
        ) { result in
            if case .success = result { model.binderExported() }
            model.finishExport(result, message: "Binder saved")
        }
    }

    @ViewBuilder private var pages: some View {
        if let current {
            HStack {
                Text("\(current.pageCount) pages").font(.subheadline.weight(.semibold).monospacedDigit())
                Spacer()
                Button(showsLargePages ? "Smaller Pages" : "Larger Pages") { showsLargePages.toggle() }.frame(minHeight: 44)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: showsLargePages ? 1 : 2), spacing: 12) {
                ForEach(1...max(1, current.pageCount), id: \.self) { page in
                    PDFPageImage(data: current.data, page: page, pageCount: current.pageCount)
                }
            }
        } else if let problem {
            VStack(alignment: .leading, spacing: 10) {
                ProblemRow(text: problem)
                if let diagnosticCode {
                    DiagnosticCodeRow(code: diagnosticCode)
                }
                Button("Try Again") { Task { await render() } }.buttonStyle(FilledButtonStyle())
            }
            .garageCard()
        } else {
            ProgressView("Making your binder…").frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    private func render() async {
        let requested = toggles
        problem = nil
        diagnosticCode = nil
        do {
            let data = try await model.renderBinder(vehicle.recordID, toggles: requested)
            let pageCount = await Task.detached { PDFPageImage.document(data)?.numberOfPages ?? 0 }.value
            guard !Task.isCancelled, requested == toggles else { return }
            guard pageCount > 0 else { throw CocoaError(.fileReadCorruptFile) }
            rendered = Rendered(toggles: requested, data: data, pageCount: pageCount)
        } catch {
            guard !Task.isCancelled else { return }
            problem = String(localized: "The binder could not be made. \(Display.error(error))")
            diagnosticCode = Display.diagnosticCode(for: error)
        }
    }
}

/// Draws one PDF page with CoreGraphics when it scrolls into view.
private struct PDFPageImage: View {
    let data: Data
    let page: Int
    let pageCount: Int
    @State private var image: CGImage?

    private struct Request: Equatable { let data: Data; let page: Int }

    var body: some View {
        ZStack {
            if let image { Image(platformImage: platformImage(cgImage: image)).resizable().scaledToFit() } else {
                Color.white.aspectRatio(8.5 / 11, contentMode: .fit)
            }
        }
        .clipShape(.rect(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(GarageTheme.separator) }
        .accessibilityElement()
        .accessibilityLabel("Page \(page) of \(pageCount)")
        .accessibilityAddTraits(.isImage)
        .task(id: Request(data: data, page: page)) {
            let (data, page) = (data, page)
            let drawn = await Task.detached { Self.draw(data, page: page) }.value
            if !Task.isCancelled { image = drawn }
        }
    }

    nonisolated static func document(_ data: Data) -> CGPDFDocument? {
        CGDataProvider(data: data as CFData).flatMap { CGPDFDocument($0) }
    }

    private nonisolated static func draw(_ data: Data, page: Int, width: CGFloat = 1_100) -> CGImage? {
        guard let page = document(data)?.page(at: page) else { return nil }
        let box = page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = width / box.width
        let size = CGSize(width: width, height: (box.height * scale).rounded())
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        return context.makeImage()
    }
}
