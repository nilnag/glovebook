import Foundation
import GlovebookCore

public enum BackupDirectoryError: Error, Sendable, Equatable {
    case invalidDirectory(String)
    case symbolicLinkRejected(String)
    case fileTooLarge(path: String, bytes: Int, maximum: Int)
    case packageTooLarge(maximumBytes: Int)
    case tooManyFiles(maximum: Int)
    case missingFile(String)
    case unreadableFile(String)
    case writeFailed(String)
    /// The files were read, but their contents failed a check.
    case validation(BackupValidationError)
}

extension BackupDirectoryError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidDirectory(let name): "\(name) is not a Glovebook backup."
        case .symbolicLinkRejected(let path): "The backup contains a link instead of a file: \(path)."
        case .fileTooLarge(let path, _, let maximum):
            "\(path) is larger than the \(maximum / (1024 * 1024)) MB limit for one file."
        case .packageTooLarge(let maximum): "The backup is larger than the \(maximum / (1024 * 1024)) MB limit."
        case .tooManyFiles(let maximum): "The backup holds more than \(maximum) files, which is the limit."
        case .missingFile(let path): "The backup is incomplete: \(path) is missing."
        case .unreadableFile(let path): "\(path) could not be read. If it is in iCloud, download it first."
        case .writeFailed(let reason): "The backup could not be saved. \(reason)"
        case .validation: "The backup is damaged or was changed after it was made. Try another copy."
        }
    }
}

/// The only file and folder names a backup package may hold.
enum BackupFilename {
    static let receiptsFolder = "receipts"
    static let finderMetadata = ".DS_Store"
    static let manifest = "manifest.json"
    private static let topLevel: Set<String> = [
        manifest, "vehicles.json", "fuel_entries.json", "service_entries.json", "maintenance_rules.json",
        "records.csv",
    ]

    static func isReceipt(_ name: String) -> Bool { BackupPackageCodec.isValidReceiptFilename(name) }

    /// `folder` is nil for the package root.
    static func isAllowed(_ name: String, in folder: String?) -> Bool {
        folder == nil ? topLevel.contains(name) : folder == receiptsFolder && isReceipt(name)
    }

    static func path(_ name: String, in folder: String?) -> String { folder.map { "\($0)/\(name)" } ?? name }
}

/// Moves `.glovebookbackup` packages between memory, disk, and `FileWrapper`.
/// Sizes and names are checked before any file contents are loaded.
public enum BackupDirectoryStore: Sendable {
    public static let maximumFileBytes = 16 * 1024 * 1024
    public static let maximumTotalBytes = 256 * 1024 * 1024
    public static let maximumFileCount = 10_000

    // MARK: Disk

    /// Builds the package in a hidden folder beside the destination, then swaps it in as one step.
    /// A crash or a full disk leaves any earlier backup untouched.
    public static func writePackage(_ package: SerializedBackupPackage, to destinationURL: URL) throws {
        let files = try checkedFiles(of: package)
        let destination = destinationURL.standardizedFileURL
        let parent = destination.deletingLastPathComponent()
        guard destination.isFileURL, destination.path != parent.path, isFolder(parent) else {
            throw BackupDirectoryError.invalidDirectory(destination.lastPathComponent)
        }
        let replacesExisting = try canReplaceItem(at: destination)

        let manager = FileManager.default
        let staging = parent.appendingPathComponent(
            ".\(destination.lastPathComponent).staging-\(UUID().uuidString)", isDirectory: true
        )
        defer { try? manager.removeItem(at: staging) }
        do {
            try manager.createDirectory(at: staging, withIntermediateDirectories: false)
            if files.contains(where: { $0.folder != nil }) {
                try manager.createDirectory(
                    at: staging.appendingPathComponent(BackupFilename.receiptsFolder, isDirectory: true),
                    withIntermediateDirectories: false
                )
            }
            for file in files {
                let folder = file.folder.map { staging.appendingPathComponent($0, isDirectory: true) } ?? staging
                try file.data.write(
                    to: folder.appendingPathComponent(file.name, isDirectory: false), options: .withoutOverwriting
                )
            }
            if replacesExisting {
                _ = try manager.replaceItemAt(destination, withItemAt: staging)
            } else {
                try manager.moveItem(at: staging, to: destination)
            }
        } catch {
            throw BackupDirectoryError.writeFailed((error as NSError).localizedDescription)
        }
    }

    /// Ignores `.DS_Store`, which Finder adds on its own. Any other extra file is refused.
    public static func readPackage(
        from packageURL: URL
    ) throws -> (manifest: BackupManifest, payload: BackupPayload) {
        let root = packageURL.standardizedFileURL
        guard root.isFileURL, let (type, _) = attributes(of: root) else {
            throw BackupDirectoryError.invalidDirectory(root.lastPathComponent)
        }
        guard type != .typeSymbolicLink else {
            throw BackupDirectoryError.symbolicLinkRejected(root.lastPathComponent)
        }
        guard type == .typeDirectory else { throw BackupDirectoryError.invalidDirectory(root.lastPathComponent) }

        var limits = LimitCounter()
        var found: [(path: String, url: URL)] = []
        func scan(_ folderURL: URL, folder: String?) throws {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folderURL.path) else {
                throw BackupDirectoryError.unreadableFile(folder ?? root.lastPathComponent)
            }
            for name in names.sorted() {
                let path = BackupFilename.path(name, in: folder)
                let url = folderURL.appendingPathComponent(name, isDirectory: false)
                guard let (type, size) = attributes(of: url) else { throw BackupDirectoryError.unreadableFile(path) }
                switch try classify(
                    name, in: folder, isLink: type == .typeSymbolicLink, isFile: type == .typeRegular,
                    isFolder: type == .typeDirectory
                ) {
                case .ignored: continue
                case .receiptsFolder: try scan(url, folder: name)
                case .file:
                    try limits.add(path, bytes: size)
                    found.append((path, url))
                }
            }
        }
        try scan(root, folder: nil)

        var files: [String: Data] = [:]
        var loaded = LimitCounter()
        for (path, url) in found {
            let data = try readRegularFile(at: url, path: path)
            // A file can grow after the first check, so count what was really read.
            try loaded.add(path, bytes: data.count)
            files[path] = data
        }
        return try decode(files)
    }

    // MARK: FileWrapper

    public static func makeFileWrapper(for package: SerializedBackupPackage) throws -> FileWrapper {
        var root: [String: FileWrapper] = [:]
        var receipts: [String: FileWrapper] = [:]
        for file in try checkedFiles(of: package) {
            let wrapper = FileWrapper(regularFileWithContents: file.data)
            wrapper.preferredFilename = file.name
            if file.folder == nil { root[file.name] = wrapper } else { receipts[file.name] = wrapper }
        }
        if !receipts.isEmpty {
            let folder = FileWrapper(directoryWithFileWrappers: receipts)
            folder.preferredFilename = BackupFilename.receiptsFolder
            root[BackupFilename.receiptsFolder] = folder
        }
        return FileWrapper(directoryWithFileWrappers: root)
    }

    public static func readFileWrapper(
        _ wrapper: FileWrapper
    ) throws -> (manifest: BackupManifest, payload: BackupPayload) {
        let rootName = wrapper.filename ?? wrapper.preferredFilename ?? "backup"
        guard !wrapper.isSymbolicLink else { throw BackupDirectoryError.symbolicLinkRejected(rootName) }
        guard wrapper.isDirectory else { throw BackupDirectoryError.invalidDirectory(rootName) }

        var limits = LimitCounter()
        var found: [(path: String, wrapper: FileWrapper)] = []
        func scan(_ parent: FileWrapper, folder: String?) throws {
            for (name, child) in (parent.fileWrappers ?? [:]).sorted(by: { $0.key < $1.key }) {
                let path = BackupFilename.path(name, in: folder)
                switch try classify(
                    name, in: folder, isLink: child.isSymbolicLink, isFile: child.isRegularFile,
                    isFolder: child.isDirectory
                ) {
                case .ignored: continue
                case .receiptsFolder: try scan(child, folder: name)
                case .file:
                    // A wrapper without a recorded size was built in memory, so its contents are already loaded.
                    let recorded = (child.fileAttributes[FileAttributeKey.size.rawValue] as? NSNumber)?.intValue
                    try limits.add(path, bytes: recorded ?? child.regularFileContents?.count ?? 0)
                    found.append((path, child))
                }
            }
        }
        try scan(wrapper, folder: nil)

        var files: [String: Data] = [:]
        var loaded = LimitCounter()
        for (path, child) in found {
            guard let data = child.regularFileContents else { throw BackupDirectoryError.unreadableFile(path) }
            try loaded.add(path, bytes: data.count)
            files[path] = data
        }
        return try decode(files)
    }

    // MARK: Shared checks

    private enum Item { case ignored, receiptsFolder, file }

    private static func classify(
        _ name: String, in folder: String?, isLink: Bool, isFile: Bool, isFolder: Bool
    ) throws -> Item {
        let path = BackupFilename.path(name, in: folder)
        if isLink { throw BackupDirectoryError.symbolicLinkRejected(path) }
        if isFile, name == BackupFilename.finderMetadata { return .ignored }
        if isFolder, folder == nil, name == BackupFilename.receiptsFolder { return .receiptsFolder }
        guard isFile, BackupFilename.isAllowed(name, in: folder) else {
            throw BackupDirectoryError.validation(.unexpectedFile(path))
        }
        return .file
    }

    private struct LimitCounter {
        private var count = 0
        private var total = 0

        mutating func add(_ path: String, bytes: Int) throws {
            count += 1
            guard count <= maximumFileCount else {
                throw BackupDirectoryError.tooManyFiles(maximum: maximumFileCount)
            }
            guard bytes <= maximumFileBytes else {
                throw BackupDirectoryError.fileTooLarge(path: path, bytes: bytes, maximum: maximumFileBytes)
            }
            total += bytes
            guard total <= maximumTotalBytes else {
                throw BackupDirectoryError.packageTooLarge(maximumBytes: maximumTotalBytes)
            }
        }
    }

    /// Applies the reading limits when writing too, so every saved backup can be restored.
    private static func checkedFiles(
        of package: SerializedBackupPackage
    ) throws -> [(folder: String?, name: String, data: Data)] {
        var limits = LimitCounter()
        let files = try package.files.sorted { $0.key < $1.key }.map { path, data in
            let prefix = BackupFilename.receiptsFolder + "/"
            let folder = path.hasPrefix(prefix) ? BackupFilename.receiptsFolder : nil
            let name = folder == nil ? path : String(path.dropFirst(prefix.count))
            guard BackupFilename.isAllowed(name, in: folder) else {
                throw BackupDirectoryError.validation(.invalidPath(path))
            }
            try limits.add(path, bytes: data.count)
            return (folder: folder, name: name, data: data)
        }
        guard package.files[BackupFilename.manifest] != nil else {
            throw BackupDirectoryError.missingFile(BackupFilename.manifest)
        }
        return files
    }

    private static func decode(
        _ files: [String: Data]
    ) throws -> (manifest: BackupManifest, payload: BackupPayload) {
        do {
            return try BackupPackageCodec.decode(files: files)
        } catch let error as BackupValidationError {
            if case .missingFile(let path) = error { throw BackupDirectoryError.missingFile(path) }
            throw BackupDirectoryError.validation(error)
        }
    }

    // MARK: File system helpers

    /// Describes the item itself, without following a link.
    private static func attributes(of url: URL) -> (type: FileAttributeType, size: Int)? {
        guard let values = try? FileManager.default.attributesOfItem(atPath: url.path),
              let type = values[.type] as? FileAttributeType
        else { return nil }
        return (type, (values[.size] as? NSNumber)?.intValue ?? 0)
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Only an empty folder or an earlier backup may be replaced, so a wrong path cannot erase other files.
    private static func canReplaceItem(at url: URL) throws -> Bool {
        guard let (type, _) = attributes(of: url) else { return false }
        guard type != .typeSymbolicLink else {
            throw BackupDirectoryError.symbolicLinkRejected(url.lastPathComponent)
        }
        guard type == .typeDirectory,
              let names = try? FileManager.default.contentsOfDirectory(atPath: url.path),
              names.contains(BackupFilename.manifest) || names.allSatisfy({ $0 == BackupFilename.finderMetadata })
        else { throw BackupDirectoryError.invalidDirectory(url.lastPathComponent) }
        return true
    }

    /// Refuses a link swapped in after the scan, and stops reading just past the size limit.
    private static func readRegularFile(at url: URL, path: String) throws -> Data {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw errno == ELOOP
                ? BackupDirectoryError.symbolicLinkRejected(path) : BackupDirectoryError.unreadableFile(path)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            return try handle.read(upToCount: maximumFileBytes + 1) ?? Data()
        } catch {
            throw BackupDirectoryError.unreadableFile(path)
        }
    }
}
