import SwiftUI
import UniformTypeIdentifiers

/// Removes an app with the files it left around: drop it here or pick it
/// from the list, look at what was found, then move it all to the Trash.
struct AppsPage: View {
    @State private var showsLoginItems = false
    @State private var apps: [RemovableApp]?
    @State private var query = ""
    @State private var selected: RemovableApp?
    @State private var isTargeted = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsPageHeader(tab: .apps) { EmptyView() }
            if selected == nil {
                Picker("", selection: $showsLoginItems) {
                    Text(Localizer.string("apps.tab")).tag(false)
                    Text(Localizer.string("login.items")).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if showsLoginItems && selected == nil {
                LoginItemsView()
            } else if let selected {
                AppRemovalView(app: selected) { result in
                    self.selected = nil
                    if let result {
                        message = result
                        load()
                    }
                }
                .id(selected.id)
            } else {
                dropArea
                if let message { Text(message).font(.callout).fixedSize(horizontal: false, vertical: true) }
                list
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in show(url) }
            }
            return true
        }
        .onAppear {
            load()
            if let url = AppRemovalService.pending { show(url) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AppRemovalService.showNotification)) { note in
            if let url = note.object as? URL { show(url) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AppRemovalService.showLoginItems)) { _ in
            selected = nil
            showsLoginItems = true
        }
    }

    private var dropArea: some View {
        VStack(spacing: 6) {
            Image(systemName: "arrow.down.app.fill").font(.system(size: 28)).foregroundStyle(SettingsTab.apps.tintColor)
            Text(Localizer.string("apps.drop")).font(.system(size: 14, weight: .semibold))
            Text(Localizer.string("apps.drop.d")).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 122)
        .background(SettingsTab.apps.tintColor.opacity(isTargeted ? 0.22 : 0.09), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(SettingsTab.apps.tintColor.opacity(isTargeted ? 1 : 0.45), style: StrokeStyle(lineWidth: 1.5, dash: isTargeted ? [] : [6, 5]))
        }
        .animation(.easeOut(duration: 0.15), value: isTargeted)
    }

    private var filtered: [RemovableApp] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return (apps ?? []).filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
    }

    @ViewBuilder private var list: some View {
        TextField(Localizer.string("notch.search"), text: $query).textFieldStyle(.roundedBorder)
        if apps == nil {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filtered) { app in
                        Button { message = nil; selected = app } label: { AppRow(app: app) }.buttonStyle(.plain)
                    }
                }
                .padding(6)
            }
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func load() {
        Task { apps = await Task.detached { AppRemovalService.installed() }.value }
    }

    private func show(_ url: URL) {
        AppRemovalService.pending = nil
        message = nil
        if let app = AppRemovalService.app(at: url) {
            selected = app
        } else {
            selected = nil
            message = String(format: Localizer.string("apps.refused"), url.deletingPathExtension().lastPathComponent)
        }
    }
}

private struct AppRow: View {
    let app: RemovableApp
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 28, height: 28)
            Text(app.name).lineLimit(1)
            Text(app.version).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(isHovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

/// What goes with one app. Files that only might be its own start unticked.
private struct AppRemovalView: View {
    let app: RemovableApp
    /// With a message once something happened, nil for Back.
    let onDone: (String?) -> Void

    @State private var files: [Leftover]?
    @State private var ticked: Set<String> = []
    @State private var sizes: [String: Int64] = [:]
    @State private var hasOtherCopy = false
    @State private var isRunning = false
    @State private var isBusy = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.title3.weight(.semibold))
                    Text([app.version, sizeText(app.id)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }
            if let files {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if files.isEmpty { Text(Localizer.string("apps.none")).foregroundStyle(.secondary) }
                        group("apps.certain", files.filter { $0.confidence == .certain })
                        group("apps.possible", files.filter { $0.confidence == .possible })
                        group("apps.system", files.filter { $0.confidence == .system })
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if hasOtherCopy { notice("apps.copy") }
            if let problem { notice(problem) }
            HStack(spacing: 10) {
                Button(Localizer.string("apps.back")) { onDone(nil) }.disabled(isBusy)
                Caption("apps.footer")
                Spacer(minLength: 8)
                if isBusy { ProgressView().controlSize(.small) }
                Button(Localizer.string(isRunning ? "apps.quit_remove" : "apps.remove"), role: .destructive) { remove() }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(isBusy || files == nil)
            }
        }
        .task { await look() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            isRunning = !AppRemovalService.running(app).isEmpty
        }
    }

    @ViewBuilder private func group(_ title: String, _ items: [Leftover]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Localizer.string(title)).font(.headline)
                    if title != "apps.certain" { Caption(title + ".d") }
                }
                ForEach(items) { item in
                    HStack(spacing: 8) {
                        if item.confidence == .system {
                            Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).frame(width: 16)
                        } else {
                            Toggle("", isOn: Binding(get: { ticked.contains(item.id) },
                                                     set: { if $0 { ticked.insert(item.id) } else { ticked.remove(item.id) } }))
                                .labelsHidden()
                                .toggleStyle(.checkbox)
                                .accessibilityLabel(item.url.lastPathComponent)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Text((item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        Text(sizeText(item.id)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help(Localizer.string("notch.reveal"))
                            .accessibilityLabel(Localizer.string("notch.reveal"))
                    }
                }
            }
        }
    }

    private func notice(_ key: String) -> some View {
        Label(Localizer.string(key), systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func sizeText(_ id: String) -> String {
        sizes[id].map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? ""
    }

    private func look() async {
        isRunning = !AppRemovalService.running(app).isEmpty
        let app = app
        let (found, copy) = await Task.detached { (AppRemovalService.leftovers(of: app), AppRemovalService.hasOtherCopy(app)) }.value
        guard !Task.isCancelled else { return }
        hasOtherCopy = copy
        // The other copy still needs them.
        ticked = copy ? [] : Set(found.filter { $0.confidence == .certain }.map(\.id))
        files = found
        for url in [app.url] + found.filter({ !$0.isProtected }).map(\.url) {
            let measuring = Task.detached(priority: .utility) { AppRemovalService.size(url) }
            sizes[url.path] = await withTaskCancellationHandler { await measuring.value } onCancel: { measuring.cancel() }
            if Task.isCancelled { return }
        }
    }

    private func remove() {
        isBusy = true
        problem = nil
        let chosen = (files ?? []).filter { ticked.contains($0.id) && $0.confidence != .system }.map(\.url)
        Task {
            let outcome = await AppRemovalService.remove(app, with: chosen)
            isBusy = false
            switch outcome {
            case .removed(let left) where left.isEmpty: onDone(String(format: Localizer.string("apps.done"), app.name))
            case .removed(let left):
                onDone(String(format: Localizer.string("apps.done_partly"), app.name) + "\n"
                       + left.map { ($0.path as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n"))
            case .stillRunning: problem = "apps.still_running"
            case .appStayed: problem = "apps.stayed"
            }
        }
    }
}
