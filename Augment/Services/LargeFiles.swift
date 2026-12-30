import Foundation

struct LargeFile: Identifiable, Equatable {
    let url: URL
    let size: Int64
    let modified: Date?
    /// Also removed from the user's other devices when it is deleted.
    let isInCloud: Bool
    var id: String { url.path }
}

/// Finds what takes the most room in a folder.
enum LargeFiles {
    static let minimum: Int64 = 50_000_000
    static let limit = 200

    /// Collections that apps manage themselves; throwing one away loses years
    /// of pictures or music.
    private static let untouchable: Set<String> = ["photoslibrary", "photolibrary", "aplibrary", "musiclibrary", "tvlibrary", "imovielibrary",
                                                   "fcpbundle", "logicx", "band", "app"]

    /// Biggest first. Skips hidden files and, in a home folder, Library:
    /// those belong to apps. A package counts as one file.
    static func scan(_ root: URL, minimum: Int64 = minimum, progress: @escaping (Int) -> Void = { _ in }) -> [LargeFile] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .totalFileAllocatedSizeKey,
                                         .contentModificationDateKey, .isUbiquitousItemKey]
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library").path
        var found: [LargeFile] = []
        var seen = 0
        while !Task.isCancelled {
            let more: Bool = autoreleasepool {
                guard let url = files.nextObject() as? URL else { return false }
                seen += 1
                if seen % 5_000 == 0 { progress(seen) }
                guard let values = try? url.resourceValues(forKeys: keys) else { return true }
                var size: Int64 = 0
                if values.isRegularFile == true {
                    size = Int64(values.totalFileAllocatedSize ?? 0)
                } else if values.isDirectory == true {
                    if url.path == library { files.skipDescendants() }
                    guard values.isPackage == true, !untouchable.contains(url.pathExtension.lowercased()) else { return true }
                    size = AppRemovalService.size(url)
                }
                if size >= minimum {
                    found.append(LargeFile(url: url, size: size, modified: values.contentModificationDate, isInCloud: values.isUbiquitousItem == true))
                }
                return true
            }
            if !more { break }
        }
        return Array(found.sorted { $0.size > $1.size }.prefix(limit))
    }
}
