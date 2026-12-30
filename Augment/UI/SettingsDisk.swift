import SwiftUI

/// The biggest files in a folder, to look at and move to the Trash.
struct DiskPage: View {
    @State private var folder = FileManager.default.homeDirectoryForCurrentUser
    @State private var files: [LargeFile]?
    @State private var ticked: Set<String> = []
    @State private var scanned = 0
    @State private var scan: Task<Void, Never>?
    @State private var message: String?
    @State private var space: (free: Int64, total: Int64)?

    private let tint = SettingsTab.disk.tintColor

    /// `files` and `ticked` are only given to draw the page in tests.
    init(files: [LargeFile]? = nil, ticked: Set<String> = []) {
        _files = State(initialValue: files)
        _ticked = State(initialValue: ticked)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsPageHeader(tab: .disk) { EmptyView() }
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
                    Text(Localizer.string("disk.none")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    list(files)
                    bottom(files)
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "doc.text.magnifyingglass").font(.system(size: 34)).foregroundStyle(tint)
                    Text(Localizer.string("disk.intro")).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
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
                    HStack(spacing: 10) {
                        Toggle("", isOn: Binding(get: { ticked.contains(file.id) }, set: { if $0 { ticked.insert(file.id) } else { ticked.remove(file.id) } }))
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                            .accessibilityLabel(file.url.lastPathComponent)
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
            if !chosen.isEmpty { Text(text(chosen.reduce(0) { $0 + $1.size })).monospacedDigit().fontWeight(.semibold) }
            Button(Localizer.string("apps.remove"), role: .destructive) { trash(chosen) }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(chosen.isEmpty)
        }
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
        message = nil
    }

    private func start() {
        files = nil
        ticked = []
        message = nil
        scanned = 0
        let folder = folder
        scan = Task {
            let work = Task.detached(priority: .userInitiated) {
                LargeFiles.scan(folder) { count in Task { @MainActor in scanned = count } }
            }
            let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            files = found
            scan = nil
        }
    }

    private func stop() {
        scan?.cancel()
        scan = nil
    }

    private func trash(_ chosen: [LargeFile]) {
        let failed = chosen.filter { (try? FileManager.default.trashItem(at: $0.url, resultingItemURL: nil)) == nil }
        let gone = Set(chosen.map(\.id)).subtracting(failed.map(\.id))
        files?.removeAll { gone.contains($0.id) }
        ticked = []
        message = failed.isEmpty ? Localizer.string("disk.done")
            : Localizer.string("disk.failed") + " " + failed.map(\.url.lastPathComponent).joined(separator: ", ")
        readSpace()
    }

    private func readSpace() {
        let values = try? FileManager.default.homeDirectoryForCurrentUser
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        if let free = values?.volumeAvailableCapacityForImportantUsage, let total = values?.volumeTotalCapacity { space = (free, Int64(total)) }
    }
}
