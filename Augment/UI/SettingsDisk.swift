import SwiftUI

/// What takes up room for nothing: big files, old downloads and copies.
struct DiskPage: View {
    enum Mode: String, CaseIterable { case big, old, same }

    @State private var mode = Mode.big
    /// Files with the same content belong together; empty in the other modes.
    @State private var groups: [[String]] = []
    @State private var folder = FileManager.default.homeDirectoryForCurrentUser
    @State private var files: [LargeFile]?
    @State private var ticked: Set<String> = []
    @State private var scanned = 0
    @State private var scan: Task<Void, Never>?
    @State private var message: String?
    @State private var space: (free: Int64, total: Int64)?

    private let tint = SettingsTab.disk.tintColor

    /// `files` and `ticked` are only given to draw the page in tests.
    init(files: [LargeFile]? = nil, ticked: Set<String> = [], groups: [[String]] = []) {
        _groups = State(initialValue: groups)
        _mode = State(initialValue: groups.isEmpty ? .big : .same)
        _files = State(initialValue: files)
        _ticked = State(initialValue: ticked)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsPageHeader(tab: .disk) { EmptyView() }
            Picker("", selection: Binding(get: { mode }, set: change)) {
                ForEach(Mode.allCases, id: \.self) { Text(Localizer.string("disk.\($0.rawValue)")).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            summary
            if let message { Text(message).font(.callout).fixedSize(horizontal: false, vertical: true) }
            if scan != nil {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(String(format: Localizer.string("disk.scanning"), scanned.formatted())).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    Button(Localizer.string("disk.stop")) { stop() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let files {
                if files.isEmpty {
                    Text(Localizer.string("disk.\(mode.rawValue).none")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    list(files)
                    bottom(files)
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: mode == .big ? "doc.text.magnifyingglass" : mode == .old ? "arrow.down.circle" : "doc.on.doc").font(.system(size: 34)).foregroundStyle(tint)
                    Text(Localizer.string("disk.\(mode.rawValue).intro")).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { readSpace() }
        .onDisappear { stop() }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let space, space.total > 0 {
                HStack {
                    Text(Localizer.string("disk.space")).fontWeight(.semibold)
                    Spacer()
                    Text(String(format: Localizer.string("disk.free"), text(space.free), text(space.total))).foregroundStyle(.secondary)
                }
                GeometryReader { area in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(tint.gradient).frame(width: area.size.width * CGFloat(space.total - space.free) / CGFloat(space.total))
                    }
                }
                .frame(height: 10)
            }
            HStack(spacing: 8) {
                Image(systemName: "folder.fill").foregroundStyle(tint)
                Text(folder == FileManager.default.homeDirectoryForCurrentUser ? FileManager.default.displayName(atPath: folder.path) : (folder.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                Button(Localizer.string("disk.choose")) { choose() }.controlSize(.small)
                Spacer(minLength: 8)
                Button(Localizer.string(files == nil ? "disk.scan" : "disk.again")) { start() }.buttonStyle(.borderedProminent).tint(tint)
            }
            .disabled(scan != nil)
        }
        .padding(14)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func list(_ files: [LargeFile]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(files) { file in
                    if groups.contains(where: { $0.first == file.id }), file.id != files.first?.id { Divider().padding(.vertical, 6) }
                    HStack(spacing: 10) {
                        Toggle("", isOn: Binding(get: { ticked.contains(file.id) }, set: { tick(file.id, $0) }))
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                            .accessibilityLabel(file.url.lastPathComponent)
                            .disabled(isLastCopy(file.id))
                            .help(isLastCopy(file.id) ? Localizer.string("disk.last") : "")
                        Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path)).resizable().frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                if file.isInCloud {
                                    Image(systemName: "icloud").font(.caption).foregroundStyle(.secondary).help(Localizer.string("disk.cloud"))
                                        .accessibilityLabel(Localizer.string("disk.cloud"))
                                }
                            }
                            Text((file.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        if let date = file.modified { Text(date, format: .dateTime.day().month().year()).font(.caption).foregroundStyle(.secondary) }
                        Text(text(file.size)).monospacedDigit().frame(width: 72, alignment: .trailing)
                        Button { NSWorkspace.shared.activateFileViewerSelecting([file.url]) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help(Localizer.string("notch.reveal"))
                            .accessibilityLabel(Localizer.string("notch.reveal"))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
            }
            .padding(6)
        }
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func bottom(_ files: [LargeFile]) -> some View {
        let chosen = files.filter { ticked.contains($0.id) }
        return HStack(spacing: 10) {
            Caption(chosen.contains(where: \.isInCloud) ? "disk.cloud" : "disk.footer")
            Spacer(minLength: 8)
            if mode == .same {
                Button(Localizer.string("disk.tick_copies")) { ticked = Set(groups.flatMap { $0.dropFirst() }) }
            }
            if !chosen.isEmpty { Text(text(chosen.reduce(0) { $0 + $1.size })).monospacedDigit().fontWeight(.semibold) }
            Button(Localizer.string("apps.remove"), role: .destructive) { trash(chosen) }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(chosen.isEmpty)
        }
    }

    private func change(_ new: Mode) {
        stop()
        mode = new
        files = nil
        groups = []
        ticked = []
        message = nil
        let home = FileManager.default.homeDirectoryForCurrentUser
        folder = new == .old ? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? home : home
    }

    private func tick(_ id: String, _ isOn: Bool) {
        if !isOn { ticked.remove(id) } else if !isLastCopy(id) { ticked.insert(id) }
    }

    /// One of each group always stays.
    private func isLastCopy(_ id: String) -> Bool {
        guard !ticked.contains(id), let group = groups.first(where: { $0.contains(id) }) else { return false }
        return group.allSatisfy { $0 == id || ticked.contains($0) }
    }

    private func text(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folder = url
        files = nil
        groups = []
        ticked = []
        message = nil
    }

    private func start() {
        files = nil
        groups = []
        ticked = []
        message = nil
        scanned = 0
        let folder = folder, mode = mode
        scan = Task {
            let work = Task.detached(priority: .userInitiated) {
                let report: (Int) -> Void = { count in Task { @MainActor in scanned = count } }
                switch mode {
                case .big: return LargeFiles.scan(folder, progress: report).map { [$0] }
                case .old: return OldDownloads.scan(folder).map { [$0] }
                case .same: return DuplicateFiles.scan(folder, progress: report)
                }
            }
            let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            files = found.flatMap { $0 }
            groups = mode == .same ? found.map { $0.map(\.id) } : []
            scan = nil
        }
    }

    private func stop() {
        scan?.cancel()
        scan = nil
    }

    private func trash(_ chosen: [LargeFile]) {
        // A copy may only go while another one is still there, unchanged.
        let chosen = chosen.filter { file in
            guard let group = groups.first(where: { $0.contains(file.id) }) else { return groups.isEmpty }
            return files?.contains { other in
                group.contains(other.id) && !ticked.contains(other.id) && Self.isUnchanged(other)
            } == true && Self.isUnchanged(file)
        }
        let failed = chosen.filter { (try? FileManager.default.trashItem(at: $0.url, resultingItemURL: nil)) == nil }
        let gone = Set(chosen.map(\.id)).subtracting(failed.map(\.id))
        files?.removeAll { gone.contains($0.id) }
        // A file without a copy left isn't a duplicate any more.
        if !groups.isEmpty {
            groups = groups.map { $0.filter { !gone.contains($0) } }.filter { $0.count > 1 }
            let left = Set(groups.joined())
            files?.removeAll { !left.contains($0.id) }
        }
        ticked = []
        message = chosen.isEmpty ? Localizer.string("disk.changed") : failed.isEmpty ? Localizer.string("disk.done")
            : Localizer.string("disk.failed") + " " + failed.map(\.url.lastPathComponent).joined(separator: ", ")
        readSpace()
    }

    private static func isUnchanged(_ file: LargeFile) -> Bool {
        var url = file.url
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return false }
        return values.fileSize.map(Int64.init) == file.size && values.contentModificationDate == file.modified
    }

    private func readSpace() {
        let values = try? FileManager.default.homeDirectoryForCurrentUser
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        if let free = values?.volumeAvailableCapacityForImportantUsage, let total = values?.volumeTotalCapacity { space = (free, Int64(total)) }
    }
}
