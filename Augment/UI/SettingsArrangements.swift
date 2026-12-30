import SwiftUI

/// The saved window arrangements, each editable in place.
struct ArrangementRows: View {
    @ObservedObject private var service = WindowArrangementService.shared

    var body: some View {
        ForEach(Array(service.arrangements.enumerated()), id: \.element.id) { index, item in
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    TextField("", text: Binding(get: { item.name }, set: { service.rename(item.id, to: $0) }))
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .accessibilityLabel(Localizer.string("arr.name"))
                    HStack(spacing: 4) {
                        ForEach(item.bundleIDs.prefix(8), id: \.self) { id in
                            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 16, height: 16)
                            }
                        }
                        Text(String(format: Localizer.string("arr.count"), item.windows.count))
                            .font(.caption).foregroundStyle(.secondary)
                        if item.isAutomatic {
                            Image(systemName: "display.2").font(.caption).foregroundStyle(.secondary)
                                .help(Localizer.string("arr.automatic"))
                        }
                    }
                }
                Spacer(minLength: 8)
                if index < WindowArrangementService.shortcutLimit { KeyChip("⌃⌥\(index + 1)") }
                Button(Localizer.string("arr.apply")) { service.apply(item.id) }.controlSize(.small)
                Menu {
                    Button(Localizer.string("arr.replace")) { service.replace(item.id) }
                    Toggle(Localizer.string("arr.automatic"),
                           isOn: Binding(get: { item.isAutomatic }, set: { service.setAutomatic(item.id, $0) }))
                    Divider()
                    Button(Localizer.string("arr.delete"), role: .destructive) { service.delete(item.id) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(Localizer.string("set.options"))
            }
        }
        HStack {
            Caption(service.arrangements.isEmpty ? "arr.empty" : "arr.hint")
            Spacer(minLength: 12)
            Button(Localizer.string("arr.save")) { service.saveCurrent() }.disabled(service.isBusy)
        }
    }
}
