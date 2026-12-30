import AppKit
import SwiftUI

/// A small card under the menu bar, with up to two buttons. Never takes the
/// keyboard away from the app in use.
@MainActor
final class NoticePanel {
    struct Action {
        let title: String
        var isDestructive = false
        let run: @MainActor () -> Void
    }

    private var panel: NSPanel?
    private var hide: Task<Void, Never>?
    private let row: CGFloat

    /// `row` keeps notices that can be up together from covering each other.
    init(row: Int = 0) { self.row = CGFloat(row) }

    var isVisible: Bool { panel != nil }

    func show(icon: NSImage, title: String, text: String?, actions: [Action] = [], seconds: Double? = nil) {
        close()
        let host = NoticeHost(rootView: NoticeView(icon: icon, title: title, text: text, actions: actions) { [weak self] in self?.close() })
        host.frame.size = host.fittingSize
        let panel = NSPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = actions.isEmpty
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let area = (ScreenGeometry.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main)?.visibleFrame ?? .zero
        panel.setFrameOrigin(CGPoint(x: area.midX - host.frame.width / 2, y: area.maxY - host.frame.height - 10 - row * 84))
        panel.orderFrontRegardless()
        self.panel = panel
        if let seconds {
            hide = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if !Task.isCancelled { self?.close() }
            }
        }
    }

    func close() {
        hide?.cancel()
        hide = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

/// The first click counts even though the panel never becomes key.
private final class NoticeHost: NSHostingView<NoticeView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct NoticeView: View {
    let icon: NSImage
    let title: String
    let text: String?
    let actions: [NoticePanel.Action]
    let close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: icon).resizable().scaledToFit().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if let text { Text(text).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                Button(action.title) { close(); action.run() }
                    .foregroundStyle(action.isDestructive ? Color.red : Color.primary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
        .fixedSize()
        .accessibilityElement(children: .contain)
    }

    static func symbol(_ name: String, _ color: NSColor) -> NSImage {
        let settings = NSImage.SymbolConfiguration(pointSize: 26, weight: .semibold).applying(.init(paletteColors: [color]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(settings) ?? NSImage()
    }
}
