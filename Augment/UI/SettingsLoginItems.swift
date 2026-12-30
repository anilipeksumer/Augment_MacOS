import ServiceManagement
import SwiftUI

/// What macOS starts in the background, with a switch for the user's own.
struct LoginItemsView: View {
    @State private var items: [BackgroundItem]?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(Localizer.string("login.items.d")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(Localizer.string("login.items.open")) { SMAppService.openSystemSettingsLoginItems() }
            }
            if let items {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        section("login.items.own", items.filter(\.isOwn))
                        section("login.items.all", items.filter { !$0.isOwn })
                    }
                    .padding(10)
                }
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear(perform: load)
    }

    @ViewBuilder private func section(_ title: String, _ items: [BackgroundItem]) -> some View {
        Text(Localizer.string(title)).font(.headline).padding(.top, 8)
        Caption(title + ".d").padding(.bottom, 6)
        if items.isEmpty { Text(Localizer.string("login.items.none")).foregroundStyle(.secondary).padding(.vertical, 6) }
        ForEach(items) { item in
            HStack(spacing: 10) {
                Image(nsImage: icon(item)).resizable().frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).lineLimit(1)
                    if item.label != item.name { Text(item.label).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                }
                Spacer(minLength: 8)
                if item.isLeftover { Text(Localizer.string("login.items.gone")).font(.caption).foregroundStyle(.orange) }
                if item.isOwn {
                    Toggle(item.name, isOn: Binding(get: { item.isOn }, set: { set(item, $0) })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                } else {
                    Text(Localizer.string(item.isOn ? "login.items.on" : "quick.off")).font(.caption).foregroundStyle(.secondary)
                }
                Button { NSWorkspace.shared.activateFileViewerSelecting([item.file]) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(Localizer.string("notch.reveal")).accessibilityLabel(Localizer.string("notch.reveal"))
            }
            .padding(.vertical, 5)
        }
    }

    private func icon(_ item: BackgroundItem) -> NSImage {
        if let app = item.app, FileManager.default.fileExists(atPath: app) { return NSWorkspace.shared.icon(forFile: app) }
        return NSWorkspace.shared.icon(for: .unixExecutable)
    }

    private func set(_ item: BackgroundItem, _ isOn: Bool) {
        if let index = items?.firstIndex(of: item) { items?[index].isOn = isOn }
        Task {
            await Task.detached { LoginItems.set(item, on: isOn) }.value
            load()
        }
    }

    private func load() { Task { items = await Task.detached { LoginItems.background() }.value } }
}
