import CryptoKit
import Darwin
import Foundation

/// Bounded local copier for the bundled CamStudio agent skill (T026).
///
/// Trust boundary rules: only the existing chosen folder and its `camstudio` child are touched;
/// source trees must contain only regular, single-link files and real folders within fixed limits;
/// copies are private staged siblings and published atomically; an existing `camstudio` folder is
/// replaced only after explicit confirmation and only when it exactly matches the ownership manifest
/// written by a previous CamStudio install.
struct SkillInstaller: Sendable {
    static let folderName = "camstudio"
    static let markerName = ".camstudio-skill.json"
    static let maximumFileCount = 64
    static let maximumFileBytes = 256 * 1024
    static let maximumTotalBytes = 512 * 1024
    static let maximumDepth = 8
    static let markerFormat = 1

    enum Issue: Error, Equatable, Sendable, LocalizedError {
        case invalidSource
        case invalidDestination
        case symlink
        case hardLink
        case nonRegularFile
        case pathEscape
        case tooManyFiles
        case tooLarge
        case tooDeep
        case overwriteNotConfirmed
        case unrelatedContent
        case ioFailure

        var message: String {
            switch self {
            case .invalidSource: studioText("The bundled CamStudio skill is unavailable or incomplete. Reinstall CamStudio.")
            case .invalidDestination: studioText("Choose an existing local folder for the skill. Nothing was installed.")
            case .symlink: studioText("The skill or destination contains a symbolic link. Nothing was installed.")
            case .hardLink: studioText("The skill contains a hard-linked file. Nothing was installed.")
            case .nonRegularFile: studioText("The skill contains something that is not a regular file or folder. Nothing was installed.")
            case .pathEscape: studioText("The skill contains a path outside its folder. Nothing was installed.")
            case .tooManyFiles: studioText("The skill contains too many files. Nothing was installed.")
            case .tooLarge: studioText("The skill is larger than the installer limit. Nothing was installed.")
            case .tooDeep: studioText("The skill folder is nested too deeply. Nothing was installed.")
            case .overwriteNotConfirmed: studioText("The destination needs explicit confirmation before it is replaced. Nothing was changed.")
            case .unrelatedContent: studioText("A different folder named “camstudio” already exists there. Nothing was overwritten.")
            case .ioFailure: studioText("The skill could not be copied. Existing content was kept.")
            }
        }

        var errorDescription: String? { message }
    }

    enum Existing: Equatable, Sendable {
        case new
        case owned
    }

    struct Plan: Equatable, Sendable {
        let source: URL
        let destinationScope: URL
        let destination: URL
        let files: [String]
        let directories: [String]
        let fileCount: Int
        let byteCount: Int
        let existing: Existing
    }

    struct Summary: Equatable, Sendable {
        let destination: URL
        let fileCount: Int
        let byteCount: Int
        let updated: Bool
    }

    private struct OwnershipMarker: Codable, Equatable {
        let format: Int
        let name: String
        let files: [String: String]
        let directories: [String]
    }

    private struct SourceScan {
        var files: [String]
        var directories: [String]
        var digests: [String: String]
        var fileCount: Int
        var byteCount: Int
    }

    private struct ExistingScan {
        var files: [String: String]
        var directories: [String]
        var fileCount: Int
        var byteCount: Int
    }

    private static let markerLimit = 64 * 1024

    /// Validates a source skill and the chosen destination folder without writing anything.
    func plan(source: URL, destinationScope: URL) throws -> Plan {
        let scopeFD = try Self.openChosenScope(destinationScope)
        defer { close(scopeFD) }
        let existing = try Self.inspectDestination(scopeFD: scopeFD)
        let scan = try Self.scanSource(source, copyTo: nil)
        return Plan(source: source, destinationScope: destinationScope,
                    destination: destinationScope.appending(path: Self.folderName, directoryHint: .isDirectory),
                    files: scan.files, directories: scan.directories,
                    fileCount: scan.fileCount, byteCount: scan.byteCount, existing: existing)
    }

    /// Copies into a private sibling staging folder, writes the ownership manifest and renames into place.
    /// Existing owned content requires `confirmedOverwrite`; unrelated content is always refused.
    func install(source: URL, destinationScope: URL, confirmedOverwrite: Bool = false) throws -> Summary {
        let scopeFD = try Self.openChosenScope(destinationScope)
        defer { close(scopeFD) }
        let existing = try Self.inspectDestination(scopeFD: scopeFD)
        if existing == .owned && !confirmedOverwrite { throw Issue.overwriteNotConfirmed }
        let stagingName = ".\(Self.folderName)-\(UUID().uuidString).tmp"
        guard mkdirat(scopeFD, stagingName, 0o700) == 0 else { throw Issue.ioFailure }
        var published = false
        defer { if !published { Self.removeEntry(parentFD: scopeFD, name: stagingName) } }

        let stagingFD = openat(scopeFD, stagingName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard stagingFD >= 0 else { throw Issue.ioFailure }
        let scan = try Self.scanSource(source, copyTo: stagingFD)

        let marker = OwnershipMarker(format: Self.markerFormat, name: Self.folderName,
                                     files: scan.digests, directories: scan.directories)
        try Self.writeMarker(marker, inStagingAt: scopeFD, name: stagingName)

        let current = try Self.inspectDestination(scopeFD: scopeFD)
        guard current == existing else { throw Issue.unrelatedContent }
        let flags: UInt32 = existing == .owned ? UInt32(RENAME_SWAP) : UInt32(RENAME_EXCL)
        guard renameatx_np(scopeFD, stagingName, scopeFD, Self.folderName, flags) == 0 else {
            let code = errno
            if code == EEXIST || code == ENOTEMPTY { throw Issue.unrelatedContent }
            throw Issue.ioFailure
        }
        published = true
        if existing == .owned {
            Self.removeEntry(parentFD: scopeFD, name: stagingName)
        }
        return Summary(destination: destinationScope.appending(path: Self.folderName, directoryHint: .isDirectory),
                       fileCount: scan.fileCount, byteCount: scan.byteCount, updated: existing == .owned)
    }

    /// Rejects relative paths that could leave the chosen folder.
    static func relativeComponents(_ path: String) throws -> [String] {
        guard !path.isEmpty, !path.utf8.contains(0), !path.hasPrefix("/"), !path.hasSuffix("/") else {
            throw Issue.pathEscape
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw Issue.pathEscape
        }
        return parts
    }

    // MARK: Destination trust boundary

    private static func openChosenScope(_ scope: URL) throws -> Int32 {
        var leaf = stat()
        if lstat(scope.path, &leaf) == 0, leaf.st_mode & S_IFMT == S_IFLNK { throw Issue.symlink }
        let fd = open(scope.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            let code = errno
            if code == ELOOP { throw Issue.symlink }
            if code == ENOENT || code == ENOTDIR { throw Issue.invalidDestination }
            throw Issue.ioFailure
        }
        return fd
    }

    private static func inspectDestination(scopeFD: Int32) throws -> Existing {
        var info = stat()
        if fstatat(scopeFD, folderName, &info, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return .new }
            throw Issue.ioFailure
        }
        let type = info.st_mode & S_IFMT
        if type == S_IFLNK { throw Issue.symlink }
        guard type == S_IFDIR else { throw Issue.unrelatedContent }
        let destinationFD = openat(scopeFD, folderName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard destinationFD >= 0 else {
            if errno == ELOOP { throw Issue.symlink }
            throw Issue.ioFailure
        }
        defer { close(destinationFD) }
        let marker = try readMarker(destinationFD)
        let existing = try scanExisting(destinationFD)
        guard existing.files == marker.files,
              Set(existing.directories) == Set(marker.directories) else {
            throw Issue.unrelatedContent
        }
        return .owned
    }

    private static func readMarker(_ destinationFD: Int32) throws -> OwnershipMarker {
        var info = stat()
        guard fstatat(destinationFD, markerName, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { throw Issue.unrelatedContent }
            throw Issue.ioFailure
        }
        let type = info.st_mode & S_IFMT
        if type == S_IFLNK { throw Issue.symlink }
        guard type == S_IFREG, info.st_nlink == 1, info.st_size >= 0, info.st_size <= markerLimit else {
            throw Issue.unrelatedContent
        }
        let fd = openat(destinationFD, markerName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ELOOP { throw Issue.symlink }
            throw Issue.ioFailure
        }
        defer { close(fd) }
        var opened = stat()
        guard fstat(fd, &opened) == 0, opened.st_mode & S_IFMT == S_IFREG,
              opened.st_nlink == 1, opened.st_size >= 0, opened.st_size <= markerLimit else {
            throw Issue.unrelatedContent
        }
        let data = try readBounded(fd: fd, limit: markerLimit, overflow: Issue.unrelatedContent)
        guard let marker = try? JSONDecoder().decode(OwnershipMarker.self, from: data),
              marker.format == markerFormat, marker.name == folderName,
              !marker.files.keys.contains(markerName) else {
            throw Issue.unrelatedContent
        }
        try validateMarkerPaths(marker)
        return marker
    }

    private static func validateMarkerPaths(_ marker: OwnershipMarker) throws {
        for path in marker.files.keys {
            let parts = try relativeComponents(path)
            guard parts.count <= maximumDepth, parts != [markerName] else { throw Issue.unrelatedContent }
        }
        var seen = Set<String>()
        for path in marker.directories {
            let parts = try relativeComponents(path)
            let joined = parts.joined(separator: "/")
            guard parts.count <= maximumDepth, joined == path, seen.insert(joined).inserted else {
                throw Issue.unrelatedContent
            }
        }
    }

    private static func scanExisting(_ destinationFD: Int32) throws -> ExistingScan {
        var scan = ExistingScan(files: [:], directories: [], fileCount: 0, byteCount: 0)
        try walkExisting(destinationFD: destinationFD, relative: [], scan: &scan)
        scan.directories.sort()
        return scan
    }

    private static func walkExisting(destinationFD: Int32, relative: [String], scan: inout ExistingScan) throws {
        let names = try directoryNames(destinationFD)
        for name in names {
            try validateEntryName(name, relative: relative)
            let path = relative + [name]
            if relative.isEmpty && name == markerName { continue }
            var info = stat()
            guard fstatat(destinationFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw Issue.ioFailure }
            switch info.st_mode & S_IFMT {
            case S_IFLNK:
                throw Issue.symlink
            case S_IFDIR:
                guard path.count <= maximumDepth else { throw Issue.unrelatedContent }
                scan.directories.append(path.joined(separator: "/"))
                let childFD = openat(destinationFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard childFD >= 0 else {
                    if errno == ELOOP { throw Issue.symlink }
                    throw Issue.ioFailure
                }
                do {
                    try walkExisting(destinationFD: childFD, relative: path, scan: &scan)
                    close(childFD)
                } catch {
                    close(childFD)
                    throw error
                }
            case S_IFREG:
                guard path.count <= maximumDepth else { throw Issue.unrelatedContent }
                if info.st_nlink > 1 { throw Issue.hardLink }
                scan.fileCount += 1
                guard scan.fileCount <= maximumFileCount else { throw Issue.unrelatedContent }
                guard info.st_size >= 0, info.st_size <= maximumFileBytes else { throw Issue.unrelatedContent }
                let fd = openat(destinationFD, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
                guard fd >= 0 else {
                    if errno == ELOOP { throw Issue.symlink }
                    throw Issue.ioFailure
                }
                defer { close(fd) }
                var opened = stat()
                guard fstat(fd, &opened) == 0, opened.st_mode & S_IFMT == S_IFREG, opened.st_nlink == 1 else {
                    throw Issue.unrelatedContent
                }
                let digest = try digestBounded(fd: fd, limit: maximumFileBytes, overflow: Issue.unrelatedContent)
                scan.byteCount += digest.bytes
                guard scan.byteCount <= maximumTotalBytes else { throw Issue.unrelatedContent }
                scan.files[path.joined(separator: "/")] = digest.hex
            default:
                throw Issue.nonRegularFile
            }
        }
    }

    // MARK: Source trust boundary and copy

    private static func openSourceRoot(_ source: URL) throws -> Int32 {
        var leaf = stat()
        if lstat(source.path, &leaf) == 0, leaf.st_mode & S_IFMT == S_IFLNK { throw Issue.symlink }
        let fd = open(source.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            let code = errno
            if code == ELOOP { throw Issue.symlink }
            if code == ENOENT || code == ENOTDIR { throw Issue.invalidSource }
            throw Issue.ioFailure
        }
        return fd
    }

    private static func scanSource(_ source: URL, copyTo stagingRootFD: Int32?) throws -> SourceScan {
        var scan = SourceScan(files: [], directories: [], digests: [:], fileCount: 0, byteCount: 0)
        let sourceFD: Int32
        do {
            sourceFD = try openSourceRoot(source)
        } catch {
            if let stagingRootFD { close(stagingRootFD) }
            throw error
        }
        if let stagingRootFD {
            try walkSource(sourceFD: sourceFD, stagingFD: stagingRootFD, relative: [], copy: true, scan: &scan)
        } else {
            try walkSource(sourceFD: sourceFD, stagingFD: nil, relative: [], copy: false, scan: &scan)
        }
        scan.files.sort()
        scan.directories.sort()
        guard scan.files.contains("SKILL.md") else { throw Issue.invalidSource }
        return scan
    }

    private static func walkSource(sourceFD: Int32, stagingFD: Int32?, relative: [String],
                                   copy: Bool, scan: inout SourceScan) throws {
        defer {
            close(sourceFD)
            if let stagingFD { close(stagingFD) }
        }
        let names = try directoryNames(sourceFD)
        for name in names {
            try validateEntryName(name, relative: relative)
            let path = relative + [name]
            let joined = path.joined(separator: "/")
            var info = stat()
            guard fstatat(sourceFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw Issue.ioFailure }
            switch info.st_mode & S_IFMT {
            case S_IFLNK:
                throw Issue.symlink
            case S_IFDIR:
                guard path.count <= maximumDepth else { throw Issue.tooDeep }
                scan.directories.append(joined)
                let childSourceFD = openat(sourceFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard childSourceFD >= 0 else {
                    if errno == ELOOP { throw Issue.symlink }
                    throw Issue.ioFailure
                }
                var childStagingFD: Int32?
                if let stagingFD {
                    guard mkdirat(stagingFD, name, 0o755) == 0 else {
                        close(childSourceFD)
                        throw Issue.ioFailure
                    }
                    let fd = openat(stagingFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                    guard fd >= 0 else {
                        close(childSourceFD)
                        throw Issue.ioFailure
                    }
                    childStagingFD = fd
                }
                try walkSource(sourceFD: childSourceFD, stagingFD: childStagingFD, relative: path,
                               copy: copy, scan: &scan)
            case S_IFREG:
                guard path.count <= maximumDepth else { throw Issue.tooDeep }
                if relative.isEmpty && name == markerName { throw Issue.invalidSource }
                if info.st_nlink > 1 { throw Issue.hardLink }
                guard info.st_size >= 0, info.st_size <= maximumFileBytes else { throw Issue.tooLarge }
                scan.fileCount += 1
                guard scan.fileCount <= maximumFileCount else { throw Issue.tooManyFiles }
                let srcFD = openat(sourceFD, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
                guard srcFD >= 0 else {
                    if errno == ELOOP { throw Issue.symlink }
                    throw Issue.ioFailure
                }
                var dstFD: Int32 = -1
                do {
                    var opened = stat()
                    guard fstat(srcFD, &opened) == 0, opened.st_mode & S_IFMT == S_IFREG, opened.st_nlink == 1 else {
                        if opened.st_mode & S_IFMT == S_IFLNK { throw Issue.symlink }
                        if opened.st_nlink > 1 { throw Issue.hardLink }
                        throw Issue.nonRegularFile
                    }
                    guard opened.st_size >= 0, opened.st_size <= maximumFileBytes else { throw Issue.tooLarge }
                    if copy {
                        guard let stagingFD else { throw Issue.ioFailure }
                        dstFD = openat(stagingFD, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
                        guard dstFD >= 0 else { throw Issue.ioFailure }
                    }
                    let result = try copyOrHash(fd: srcFD, writeFD: copy ? dstFD : nil,
                                                currentTotal: scan.byteCount)
                    scan.byteCount += result.bytes
                    guard scan.byteCount <= maximumTotalBytes else { throw Issue.tooLarge }
                    scan.files.append(joined)
                    if copy { scan.digests[joined] = result.hex }
                } catch {
                    close(srcFD)
                    if dstFD >= 0 { close(dstFD) }
                    throw error
                }
                close(srcFD)
                if dstFD >= 0 { close(dstFD) }
            default:
                throw Issue.nonRegularFile
            }
        }
    }

    private static func validateEntryName(_ name: String, relative: [String]) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.utf8.contains(0) else {
            throw Issue.pathEscape
        }
        // Reuse the same containment rules for the accumulated relative path.
        _ = try relativeComponents((relative + [name]).joined(separator: "/"))
    }

    private static func copyOrHash(fd srcFD: Int32, writeFD: Int32?, currentTotal: Int) throws -> (hex: String, bytes: Int) {
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var total = 0
        while true {
            let count = read(srcFD, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR { continue }
                throw Issue.ioFailure
            }
            if count == 0 { break }
            total += count
            guard total <= maximumFileBytes, currentTotal + total <= maximumTotalBytes else {
                throw Issue.tooLarge
            }
            let chunk = Data(buffer[0..<count])
            hasher.update(data: chunk)
            if let writeFD {
                try writeAll(data: chunk, fd: writeFD)
            }
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (digest, total)
    }

    private static func digestBounded(fd: Int32, limit: Int, overflow: Issue) throws -> (hex: String, bytes: Int) {
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var total = 0
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR { continue }
                throw Issue.ioFailure
            }
            if count == 0 { break }
            total += count
            guard total <= limit else { throw overflow }
            hasher.update(data: Data(buffer[0..<count]))
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (digest, total)
    }

    private static func readBounded(fd: Int32, limit: Int, overflow: Issue) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR { continue }
                throw Issue.ioFailure
            }
            if count == 0 { break }
            guard data.count + count <= limit else { throw overflow }
            data.append(contentsOf: buffer[0..<count])
        }
        return data
    }

    private static func writeAll(data: Data, fd: Int32) throws {
        var offset = 0
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            while offset < raw.count {
                let count = write(fd, base.advanced(by: offset), raw.count - offset)
                if count < 0 {
                    if errno == EINTR { continue }
                    throw Issue.ioFailure
                }
                offset += count
            }
        }
    }

    private static func directoryNames(_ fd: Int32) throws -> [String] {
        let duplicate = dup(fd)
        guard duplicate >= 0 else { throw Issue.ioFailure }
        guard let directory = fdopendir(duplicate) else {
            close(duplicate)
            throw Issue.ioFailure
        }
        defer { closedir(directory) }
        var names: [String] = []
        while let entry = readdir(directory) {
            let name = entryName(entry)
            if name == "." || name == ".." { continue }
            names.append(name)
        }
        names.sort()
        return names
    }

    private static func entryName(_ entry: UnsafeMutablePointer<dirent>) -> String {
        var field = entry.pointee.d_name
        return withUnsafePointer(to: &field) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
        }
    }

    private static func writeMarker(_ marker: OwnershipMarker, inStagingAt scopeFD: Int32, name: String) throws {
        let stagingFD = openat(scopeFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard stagingFD >= 0 else { throw Issue.ioFailure }
        defer { close(stagingFD) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(marker)
        data.append(0x0A)
        let fd = openat(stagingFD, markerName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw Issue.ioFailure }
        defer { close(fd) }
        try writeAll(data: data, fd: fd)
    }

    private static func removeEntry(parentFD: Int32, name: String) {
        var info = stat()
        guard fstatat(parentFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return }
        if info.st_mode & S_IFMT == S_IFDIR {
            let fd = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if fd >= 0 {
                let duplicate = dup(fd)
                if duplicate >= 0 {
                    if let directory = fdopendir(duplicate) {
                        var children: [String] = []
                        while let entry = readdir(directory) {
                            let child = entryName(entry)
                            if child != "." && child != ".." { children.append(child) }
                        }
                        closedir(directory)
                        for child in children { removeEntry(parentFD: fd, name: child) }
                    } else {
                        close(duplicate)
                    }
                }
                close(fd)
            }
            _ = unlinkat(parentFD, name, AT_REMOVEDIR)
        } else {
            _ = unlinkat(parentFD, name, 0)
        }
    }
}
