import AppKit
import Carbon
import SwiftUI

// MARK: - Window Snapping

/// The four snap shortcuts; click one to record a new one.
struct SnapShortcutRows: View {
    @EnvironmentObject private var preferences: SharedPreferences

    @State private var shortcuts: [String: SnapShortcut] = [:]
    @State private var recordingDirection: SnapDirection?

    var body: some View {
        VStack(spacing: 10) {
            ForEach(SnapDirection.allCases) { direction in
                HStack {
                    Text(direction.displayName)
                    Spacer()
                    Button {
                        recordingDirection = recordingDirection == direction ? nil : direction
                    } label: {
                        Text(recordingDirection == direction ? Localizer.string("snapping.press") : shortcutLabel(for: direction))
                            .frame(minWidth: 70)
                    }
                    .controlSize(.small)
                    .help(Localizer.string("snapping.change"))
                    Button { resetShortcut(for: direction) } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(.borderless)
                        .help(Localizer.string("snapping.reset_help"))
                }
            }
        }
        .onAppear { loadShortcuts() }
        .background(
            ShortcutCaptureView(
                isRecording: recordingDirection != nil,
                onCapture: { modifiers, keyCode in
                    guard let dir = recordingDirection else { return }
                    shortcuts[dir.rawValue] = SnapShortcut(
                        modifiers: UInt64(modifiers.rawValue),
                        keyCode: keyCode
                    )
                    saveShortcuts()
                    recordingDirection = nil
                },
                onCancel: { recordingDirection = nil }
            )
        )
    }

    private func shortcutLabel(for direction: SnapDirection) -> String {
        let shortcut = shortcuts[direction.rawValue] ?? SnapShortcut(
            modifiers: direction.defaultModifiers.rawValue,
            keyCode: direction.defaultKeyCode
        )
        return modifierSymbols(for: shortcut.modifiers) + keyName(for: shortcut.keyCode)
    }

    private func modifierSymbols(for flags: UInt64) -> String {
        var s = ""
        let f = CGEventFlags(rawValue: flags)
        if f.contains(.maskControl) { s += "⌃" }
        if f.contains(.maskAlternate) { s += "⌥" }
        if f.contains(.maskShift) { s += "⇧" }
        if f.contains(.maskCommand) { s += "⌘" }
        return s
    }

    private func keyName(for keyCode: UInt16) -> String {
        switch Int(keyCode) {
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default:
            if let chars = keyCodeToString(keyCode) {
                return chars.uppercased()
            }
            return "Key \(keyCode)"
        }
    }

    private func keyCodeToString(_ keyCode: UInt16) -> String? {
        let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let layoutDataPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(layoutDataPtr).takeUnretainedValue() as Data
        return layoutData.withUnsafeBytes { rawBuf -> String? in
            guard let ptr = rawBuf.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return nil
            }
            var deadKeyState: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length: Int = 0
            let status = UCKeyTranslate(
                ptr,
                keyCode,
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                UInt32(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                chars.count,
                &length,
                &chars
            )
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: chars, count: length)
        }
    }

    private func resetShortcut(for direction: SnapDirection) {
        shortcuts[direction.rawValue] = SnapShortcut(
            modifiers: direction.defaultModifiers.rawValue,
            keyCode: direction.defaultKeyCode
        )
        saveShortcuts()
    }

    private func loadShortcuts() {
        let json = preferences.windowSnappingShortcuts
        guard !json.isEmpty,
              let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(SnapShortcutMap.self, from: data)
        else {
            // Populate defaults.
            for dir in SnapDirection.allCases {
                shortcuts[dir.rawValue] = SnapShortcut(
                    modifiers: dir.defaultModifiers.rawValue,
                    keyCode: dir.defaultKeyCode
                )
            }
            return
        }
        shortcuts = decoded
        // Fill in any missing directions with defaults.
        for dir in SnapDirection.allCases where shortcuts[dir.rawValue] == nil {
            shortcuts[dir.rawValue] = SnapShortcut(
                modifiers: dir.defaultModifiers.rawValue,
                keyCode: dir.defaultKeyCode
            )
        }
    }

    private func saveShortcuts() {
        guard let data = try? JSONEncoder().encode(shortcuts),
              let json = String(data: data, encoding: .utf8) else { return }
        preferences.windowSnappingShortcuts = json
    }
}

/// The fixed keys behind "Quarters, thirds and other displays".
struct SnapExtraKeys: View {
    private let rows: [(String, String)] = [
        ("set.snap_quarters", "⌃⌥ U I J K"),
        ("set.snap_thirds", "⌃⌥ D F G"),
        ("set.snap_display", "⌃⌥⌘ ← →"),
    ]

    var body: some View {
        VStack(spacing: 6) {
            ForEach(rows, id: \.0) { row in
                HStack {
                    Text(Localizer.string(row.0)).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    KeyChip(row.1)
                }
            }
        }
    }
}

/// Invisible helper view that captures key events for shortcut recording.
/// It installs a local NSEvent monitor when `isRecording` is true.
struct ShortcutCaptureView: NSViewRepresentable {
    let isRecording: Bool
    let onCapture: (NSEvent.ModifierFlags, UInt16) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if isRecording {
            if context.coordinator.monitor == nil {
                context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(
                    matching: .keyDown
                ) { [onCapture, onCancel] event in
                    if event.keyCode == 53 { // Escape
                        onCancel()
                        return nil
                    }
                    // Require at least one modifier.
                    let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
                    guard !mods.isEmpty else { return event }
                    onCapture(mods, event.keyCode)
                    return nil
                }
            }
        } else {
            if let m = context.coordinator.monitor {
                NSEvent.removeMonitor(m)
                context.coordinator.monitor = nil
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    class Coordinator {
        var monitor: Any?
        deinit {
            if let m = monitor { NSEvent.removeMonitor(m) }
        }
    }
}

