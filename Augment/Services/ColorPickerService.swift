import AppKit
import Carbon
import SwiftUI

/// ⌃⌥C: pick a colour anywhere on screen with macOS's own magnifier and copy
/// its code. The sampler belongs to the system, so no permission is needed.
@MainActor
final class ColorPickerService {
    static let shared = ColorPickerService()

    private var hotKey: GlobalHotKey?
    private var sampler: NSColorSampler?
    private var panel: NSPanel?
    private var hide: Task<Void, Never>?

    func enable() {
        guard hotKey == nil else { return }
        hotKey = GlobalHotKey(id: 3, keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(controlKey | optionKey)) {
            Task { @MainActor in ColorPickerService.shared.begin() }
        }
    }

    func disable() { hotKey = nil }

    func begin() {
        guard sampler == nil else { return }
        QuickPanelController.shared.close()
        let sampler = NSColorSampler()
        self.sampler = sampler
        sampler.show { color in
            Task { @MainActor in
                let service = ColorPickerService.shared
                service.sampler = nil
                if let color { service.copy(color) }
            }
        }
    }

    private func copy(_ color: NSColor) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return }
        let format = ColorCode(rawValue: SharedPreferences.shared.colorCodeFormat) ?? .hex
        let code = format.text(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        confirm(rgb, code)
    }

    /// The copied code beside the pointer, for a moment.
    func confirm(_ color: NSColor, _ code: String) {
        panel?.orderOut(nil)
        let host = NSHostingView(rootView: ColorCopiedView(color: Color(nsColor: color), code: code))
        host.frame.size = host.fittingSize
        let panel = NSPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let mouse = NSEvent.mouseLocation
        let area = ScreenGeometry.screen(containing: mouse)?.visibleFrame ?? .zero
        panel.setFrameOrigin(CGPoint(x: min(max(mouse.x + 14, area.minX), area.maxX - host.frame.width),
                                     y: min(max(mouse.y - host.frame.height - 14, area.minY), area.maxY - host.frame.height)))
        panel.orderFrontRegardless()
        self.panel = panel
        hide?.cancel()
        hide = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            self?.panel?.orderOut(nil)
            self?.panel = nil
        }
    }
}

struct ColorCopiedView: View {
    let color: Color
    let code: String

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(color)
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.2), lineWidth: 1))
                .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(code).font(.system(size: 13, weight: .semibold, design: .monospaced))
                Text(Localizer.string("color.copied")).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}
