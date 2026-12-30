import Foundation

public enum ReceiptFileError: Error, Sendable, Equatable {
    case invalidFilename(String)
    case outsideDirectory(String)
    case symbolicLinkRejected(String)
    /// Something other than a plain file has this name, or the folder is not a folder.
    case unexpectedItem(String)
    case missingFile(String)
    case fileTooLarge(String)
}

extension ReceiptFileError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .missingFile: "This receipt photo is not on this device."
        case .fileTooLarge: "This receipt photo is too large to open."
        case .invalidFilename, .outsideDirectory, .symbolicLinkRejected, .unexpectedItem:
            "This receipt photo has a name or location that Glovebook cannot use."
        }
    }
}

/// Reads and writes receipt images inside one folder, and never outside it.
public enum ReceiptFileStore: Sendable {
    public static func saveReceipt(jpegData: Data, filename: String, in directory: URL) throws {
        let url = try resolve(filename, in: directory)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        _ = try existingFile(at: url)
        try jpegData.write(to: url, options: .atomic)
    }

    public static func loadReceipt(filename: String, in directory: URL) throws -> Data {
        let url = try resolve(filename, in: directory)
        do {
            let folder = try PinnedFile.openFolder(url.deletingLastPathComponent().path)
            defer { close(folder) }
            return try PinnedFile.read(filename, in: folder, maximumBytes: BackupDirectoryStore.maximumFileBytes)
        } catch let failure as PinnedFile.Failure {
            switch failure {
            case .missing: throw ReceiptFileError.missingFile(filename)
            case .symbolicLink: throw ReceiptFileError.symbolicLinkRejected(filename)
            case .unexpectedType: throw ReceiptFileError.unexpectedItem(filename)
            case .tooLarge: throw ReceiptFileError.fileTooLarge(filename)
            case .unreadable: throw CocoaError(.fileReadUnknown)
            }
        }
    }

    /// Does nothing if the file is already gone.
    public static func deleteReceipt(filename: String, in directory: URL) throws {
        let url = try resolve(filename, in: directory)
        guard try existingFile(at: url) else { return }
        try FileManager.default.removeItem(at: url)
    }

    /// Deletes receipt images that no record uses, and returns their names in order.
    /// Case is ignored, because `A.jpg` and `a.jpg` are the same file on a default macOS volume.
    /// Links, folders, and files without a valid receipt name are left alone.
    public static func pruneOrphanReceipts(
        referencedFilenames: Set<String>, in directory: URL
    ) throws -> [String] {
        let folder = try checkedDirectory(directory)
        guard try itemType(at: folder) != nil else { return [] }
        let protected = Set(referencedFilenames.map { $0.lowercased() })
        var removed: [String] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() {
            guard BackupFilename.isReceipt(name), !protected.contains(name.lowercased()) else { continue }
            let url = try resolve(name, in: directory)
            guard try itemType(at: url) == .typeRegular else { continue }
            try FileManager.default.removeItem(at: url)
            removed.append(name)
        }
        return removed
    }

    // MARK: Path safety

    private static func resolve(_ filename: String, in directory: URL) throws -> URL {
        guard BackupFilename.isReceipt(filename) else { throw ReceiptFileError.invalidFilename(filename) }
        let folder = try checkedDirectory(directory)
        let url = folder.appendingPathComponent(filename, isDirectory: false).standardizedFileURL
        guard url.lastPathComponent == filename, url.deletingLastPathComponent().path == folder.path else {
            throw ReceiptFileError.outsideDirectory(filename)
        }
        return url
    }

    private static func checkedDirectory(_ directory: URL) throws -> URL {
        let folder = directory.standardizedFileURL
        guard folder.isFileURL else { throw ReceiptFileError.unexpectedItem(folder.lastPathComponent) }
        switch try itemType(at: folder) {
        case nil, .typeDirectory?: return folder
        case .typeSymbolicLink?: throw ReceiptFileError.symbolicLinkRejected(folder.lastPathComponent)
        default: throw ReceiptFileError.unexpectedItem(folder.lastPathComponent)
        }
    }

    /// Returns false for a missing file, and throws for anything that is not a plain file.
    private static func existingFile(at url: URL) throws -> Bool {
        switch try itemType(at: url) {
        case nil: return false
        case .typeRegular?: return true
        case .typeSymbolicLink?: throw ReceiptFileError.symbolicLinkRejected(url.lastPathComponent)
        default: throw ReceiptFileError.unexpectedItem(url.lastPathComponent)
        }
    }

    /// Describes the item itself, without following a link. Returns nil if nothing is there.
    private static func itemType(at url: URL) throws -> FileAttributeType? {
        do {
            return try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }
}
