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
        guard root.isFileURL, let type = itemType(at: root) else {
            throw BackupDirectoryError.invalidDirectory(root.lastPathComponent)
        }
        guard type != .typeSymbolicLink else {
            throw BackupDirectoryError.symbolicLinkRejected(root.lastPathComponent)
        }
        guard type == .typeDirectory else { throw BackupDirectoryError.invalidDirectory(root.lastPathComponent) }

        return try withPackageFiles(at: root) { found, _ in
            var files: [String: Data] = [:]
            var loaded = LimitCounter()
            for file in found {
                let data = try read(file)
                // A file can grow after the first check, so count what was really read.
                try loaded.add(file.path, bytes: data.count)
                files[file.path] = data
            }
            return try decode(files)
        }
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
                    let recorded = child.fileAttributes[FileAttributeKey.size.rawValue] as? NSNumber
                    try limits.add(path, bytes: recorded.map(byteCount) ?? child.regularFileContents?.count ?? 0)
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
            // A negative size would lower the total and let later files past the limit.
            guard bytes >= 0 else { throw BackupDirectoryError.unreadableFile(path) }
            guard bytes <= maximumFileBytes else {
                throw BackupDirectoryError.fileTooLarge(path: path, bytes: bytes, maximum: maximumFileBytes)
            }
            let (sum, overflow) = total.addingReportingOverflow(bytes)
            total = sum
            guard !overflow, total <= maximumTotalBytes else {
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

    /// A size from file attributes. One too large for `Int` becomes `Int.max` instead of wrapping to a negative.
    static func byteCount(_ size: NSNumber) -> Int {
        guard size.compare(NSNumber(value: Int.max)) != .orderedDescending else { return Int.max }
        return size.compare(0) == .orderedAscending ? -1 : size.intValue
    }

    /// Describes the item itself, without following a link.
    private static func itemType(at url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private struct PackageFile {
        let path, name: String
        /// Descriptor of the open folder that holds the file.
        let folder: Int32
    }

    /// Checks every name, type, and size, then runs `body` while the folders are still open. Files are read
    /// through those folders, so swapping one for a link after the check has no effect.
    private static func withPackageFiles<Output>(
        at root: URL, _ body: (_ files: [PackageFile], _ hasReceiptsFolder: Bool) throws -> Output
    ) throws -> Output {
        var openFolders: [Int32] = []
        defer { openFolders.forEach { close($0) } }
        var limits = LimitCounter()
        var files: [PackageFile] = []

        func scan(_ location: String, in parent: Int32, folder: String?) throws {
            let descriptor = try reporting(folder ?? root.lastPathComponent) {
                try PinnedFile.openFolder(location, in: parent)
            }
            openFolders.append(descriptor)
            let names = try reporting(folder ?? root.lastPathComponent) { try PinnedFile.names(in: descriptor) }
            for name in names.sorted() {
                let path = BackupFilename.path(name, in: folder)
                let item = try reporting(path) { try PinnedFile.describe(name, in: descriptor) }
                switch try classify(
                    name, in: folder, isLink: item.type == S_IFLNK, isFile: item.type == S_IFREG,
                    isFolder: item.type == S_IFDIR
                ) {
                case .ignored: continue
                case .receiptsFolder: try scan(name, in: descriptor, folder: name)
                case .file:
                    try limits.add(path, bytes: Int(clamping: item.size))
                    files.append(PackageFile(path: path, name: name, folder: descriptor))
                }
            }
        }
        try scan(root.path, in: AT_FDCWD, folder: nil)
        return try body(files, openFolders.count > 1)
    }

    private static func read(_ file: PackageFile) throws -> Data {
        try reporting(file.path) {
            try PinnedFile.read(file.name, in: file.folder, maximumBytes: maximumFileBytes)
        }
    }

    private static func reporting<Output>(_ path: String, _ work: () throws -> Output) throws -> Output {
        do {
            return try work()
        } catch let failure as PinnedFile.Failure {
            switch failure {
            case .symbolicLink: throw BackupDirectoryError.symbolicLinkRejected(path)
            case .tooLarge(let bytes):
                throw BackupDirectoryError.fileTooLarge(path: path, bytes: bytes, maximum: maximumFileBytes)
            case .missing, .unexpectedType, .unreadable: throw BackupDirectoryError.unreadableFile(path)
            }
        }
    }

    /// Only an empty folder or an earlier backup may be replaced, so a wrong path cannot erase other files.
    private static func canReplaceItem(at url: URL) throws -> Bool {
        guard let type = itemType(at: url) else { return false }
        guard type != .typeSymbolicLink else {
            throw BackupDirectoryError.symbolicLinkRejected(url.lastPathComponent)
        }
        guard type == .typeDirectory, (try? holdsOnlyBackupFiles(url)) == true else {
            throw BackupDirectoryError.invalidDirectory(url.lastPathComponent)
        }
        return true
    }

    /// Many apps use a file named `manifest.json`, so its contents must also be a Glovebook manifest that lists
    /// every other file in the folder. A damaged backup still counts, because replacing it is how it gets fixed.
    private static func holdsOnlyBackupFiles(_ url: URL) throws -> Bool {
        try withPackageFiles(at: url) { files, hasReceiptsFolder in
            if files.isEmpty, !hasReceiptsFolder { return true }
            guard let manifestFile = files.first(where: { $0.path == BackupFilename.manifest }) else { return false }
            let manifest = try BackupPackageCodec.decodeManifest(read(manifestFile))
            let listed = manifest.sha256ByRelativePath.keys
            let counts = [
                manifest.vehicleCount, manifest.fuelEntryCount, manifest.serviceEntryCount,
                manifest.maintenanceRuleCount,
            ]
            return counts.allSatisfy { $0 >= 0 }
                && manifest.receiptCount == listed.count { $0.hasPrefix(BackupFilename.receiptsFolder + "/") }
                && files.allSatisfy { $0.path == BackupFilename.manifest || listed.contains($0.path) }
        }
    }
}

/// Reads folders and files through open descriptors, and never follows a link in the last part of a path.
enum PinnedFile {
    enum Failure: Error, Equatable { case missing, symbolicLink, unexpectedType, tooLarge(bytes: Int), unreadable }

    /// The caller must close the descriptor.
    static func openFolder(_ path: String, in parent: Int32 = AT_FDCWD) throws -> Int32 {
        try opened(openat(parent, path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC))
    }

    static func names(in folder: Int32) throws -> [String] {
        // Opened again, because reading a folder moves the position of its descriptor.
        let descriptor = try openFolder(".", in: folder)
        guard let stream = fdopendir(descriptor) else {
            close(descriptor)
            throw Failure.unreadable
        }
        defer { closedir(stream) }
        var names: [String] = []
        errno = 0
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) {
                    String(cString: $0)
                }
            }
            if name != ".", name != ".." { names.append(name) }
        }
        guard errno == 0 else { throw Failure.unreadable }
        return names
    }

    /// Describes the item itself, without following a link.
    static func describe(_ name: String, in folder: Int32) throws -> (type: mode_t, size: Int64) {
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw Failure.unreadable }
        return (info.st_mode & S_IFMT, info.st_size)
    }

    /// Never waits on a pipe, and stops reading just past the size limit.
    static func read(_ name: String, in folder: Int32, maximumBytes: Int) throws -> Data {
        let descriptor = try opened(openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC))
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw Failure.unreadable }
        guard info.st_mode & S_IFMT == S_IFREG else { throw Failure.unexpectedType }
        guard info.st_size <= maximumBytes else { throw Failure.tooLarge(bytes: Int(clamping: info.st_size)) }
        // Now known to be a plain file, so waiting for the disk or iCloud is fine again.
        guard fcntl(descriptor, F_SETFL, 0) != -1,
              let data = try? FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
                .read(upToCount: maximumBytes + 1) ?? Data()
        else { throw Failure.unreadable }
        guard data.count <= maximumBytes else { throw Failure.tooLarge(bytes: data.count) }
        return data
    }

    private static func opened(_ descriptor: Int32) throws -> Int32 {
        guard descriptor < 0 else { return descriptor }
        switch errno {
        case ENOENT: throw Failure.missing
        case ELOOP: throw Failure.symbolicLink
        case ENOTDIR: throw Failure.unexpectedType
        default: throw Failure.unreadable
        }
    }
}
