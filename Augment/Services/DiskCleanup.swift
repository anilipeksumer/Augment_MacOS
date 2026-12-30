import CoreServices
import CryptoKit
import Foundation

/// Downloads that are probably finished with.
enum OldDownloads {
    static let days = 90.0
    private static let installers: Set<String> = ["dmg", "pkg", "mpkg", "iso", "xip"]

    static func isInstaller(_ url: URL) -> Bool { installers.contains(url.pathExtension.lowercased()) }

    /// Installers of any age, and whatever wasn't touched for a while.
    static func isListed(_ url: URL, lastUsed: Date, now: Date = Date()) -> Bool {
        isInstaller(url) || now.timeIntervalSince(lastUsed) > days * 86_400
    }

    static func scan(_ folder: URL, now: Date = Date()) -> [LargeFile] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .contentModificationDateKey, .addedToDirectoryDateKey, .isUbiquitousItemKey]
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        return items.compactMap { url -> LargeFile? in
            guard !Task.isCancelled, let values = try? url.resourceValues(forKeys: keys) else { return nil }
            // Being downloaded right now.
            guard !["crdownload", "download", "part"].contains(url.pathExtension.lowercased()) else { return nil }
            let opened = MDItemCreateWithURL(nil, url as CFURL).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
            guard let last = [opened, values.contentModificationDate, values.addedToDirectoryDate].compactMap({ $0 }).max(),
                  isListed(url, lastUsed: last, now: now) else { return nil }
            let size = values.isDirectory == true ? AppRemovalService.size(url) : Int64(values.totalFileAllocatedSize ?? 0)
            return LargeFile(url: url, size: size, modified: last, isInCloud: values.isUbiquitousItem == true)
        }
        .sorted { $0.size > $1.size }
    }
}

/// Files with exactly the same content.
enum DuplicateFiles {
    static let minimum: Int64 = 1_000_000

    /// Groups of two or more, the biggest waste first; in a group, the oldest
    /// first. Compares size, then the beginning, then all of it.
    static func scan(_ root: URL, minimum: Int64 = minimum, progress: @escaping (Int) -> Void = { _ in }) -> [[LargeFile]] {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey, .creationDateKey,
                                         .contentModificationDateKey, .isUbiquitousItemKey, .fileResourceIdentifierKey]
        guard let files = manager.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let library = manager.homeDirectoryForCurrentUser.appendingPathComponent("Library").path
        var bySize: [Int64: [(file: LargeFile, created: Date, id: NSObject?)]] = [:]
        var seen = 0
        while !Task.isCancelled {
            let more: Bool = autoreleasepool {
                guard let url = files.nextObject() as? URL else { return false }
                seen += 1
                if seen % 5_000 == 0 { progress(seen) }
                guard let values = try? url.resourceValues(forKeys: keys) else { return true }
                if values.isDirectory == true {
                    // Copies in a project are there on purpose.
                    if url.path == library || url.lastPathComponent == "node_modules" || manager.fileExists(atPath: url.path + "/.git") { files.skipDescendants() }
                    return true
                }
                // Not downloaded from iCloud: reading would download it.
                guard values.isRegularFile == true, let size = values.fileSize.map(Int64.init), size >= minimum, (values.totalFileAllocatedSize ?? 0) > 0 else { return true }
                bySize[size, default: []].append((LargeFile(url: url, size: size, modified: values.contentModificationDate, isInCloud: values.isUbiquitousItem == true),
                                                  values.creationDate ?? .distantPast, values.fileResourceIdentifier as? NSObject))
                return true
            }
            if !more { break }
        }
        var groups: [[LargeFile]] = []
        for candidates in bySize.values where candidates.count > 1 && !Task.isCancelled {
            // Two names for one file on disk take no extra room.
            var ids: Set<NSObject> = []
            let separate = candidates.sorted { $0.created < $1.created }.filter { $0.id == nil || ids.insert($0.id!).inserted }
            for start in Dictionary(grouping: separate, by: { hash($0.file.url, limit: 65_536) }) where start.key != nil && start.value.count > 1 {
                for same in Dictionary(grouping: start.value, by: { hash($0.file.url) }) where same.key != nil && same.value.count > 1 {
                    groups.append(same.value.map(\.file))
                }
            }
        }
        return Task.isCancelled ? [] : groups.sorted { waste($0) > waste($1) }
    }

    static func waste(_ group: [LargeFile]) -> Int64 { group.dropFirst().reduce(0) { $0 + $1.size } }

    /// Nil if it can't be read in full.
    static func hash(_ url: URL, limit: Int? = nil) -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        var hash = SHA256()
        var isDone = false, failed = false
        while !isDone && !failed {
            if Task.isCancelled { return nil }
            autoreleasepool {
                do {
                    guard let part = try file.read(upToCount: limit ?? 4_194_304), !part.isEmpty else { isDone = true; return }
                    hash.update(data: part)
                    if limit != nil { isDone = true }
                } catch { failed = true }
            }
        }
        return failed ? nil : Data(hash.finalize())
    }
}
