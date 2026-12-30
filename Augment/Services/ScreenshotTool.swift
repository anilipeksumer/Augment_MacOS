import AppKit
import Carbon
import CoreImage
import ScreenCaptureKit
import SwiftUI
import Vision

/// ⌃⌥S: select part of the screen, draw on it, then copy or save it. With
/// "Freeze the screen" on, the picture is taken when the keys are pressed;
/// otherwise the screen stays live until the selection is finished.
@MainActor
final class ScreenshotTool {
    static let shared = ScreenshotTool()

    /// Called after a picture was copied, for the notch's small confirmation.
    var onCopy: (() -> Void)?
    private var hotKey: GlobalHotKey?
    private var panels: [ScreenshotPanel] = []
    private var isStarting = false

    func enable() {
        guard hotKey == nil else { return }
        hotKey = GlobalHotKey(id: 2, keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | optionKey)) {
            Task { @MainActor in ScreenshotTool.shared.begin() }
        }
    }

    func disable() {
        hotKey = nil
        close()
    }

    func begin() {
        guard panels.isEmpty, !isStarting else { close(); return }
        guard FeaturePermission.screenRecording.isGranted else {
            FeaturePermission.screenRecording.request()
            return
        }
        isStarting = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isStarting = false }
            let windows = Self.windowFrames()
            var pictures: [CGDirectDisplayID: CGImage] = [:]
            if SharedPreferences.shared.screenshotFreezeEnabled {
                pictures = await ScreenPicture.all()
                guard !pictures.isEmpty else { NSSound.beep(); return }
            }
            for screen in NSScreen.screens {
                guard let id = screen.displayID else { continue }
                let panel = ScreenshotPanel(screen: screen, picture: pictures[id], windows: windows)
                panel.canvas.onFinish = { [weak self] in self?.close() }
                panel.canvas.onCopy = { [weak self] in self?.onCopy?() }
                panel.canvas.onSelect = { [weak self, weak panel] in
                    // One screen at a time: the others go once an area is chosen.
                    self?.panels.filter { $0 !== panel }.forEach { $0.orderOut(nil) }
                    panel?.makeKey()
                }
                panels.append(panel)
                panel.orderFrontRegardless()
            }
            let mouse = NSEvent.mouseLocation
            (panels.first { $0.frame.contains(mouse) } ?? panels.first)?.makeKey()
            NSCursor.crosshair.set()
        }
    }

    func close() {
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        NSCursor.arrow.set()
    }

    /// Frames of the windows on screen, front to back, in AppKit coordinates.
    private static func windowFrames() -> [CGRect] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.compactMap { entry in
            guard (entry[kCGWindowLayer as String] as? Int) == 0, (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let b = entry[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let w = b["Width"], let h = b["Height"], min(w, h) >= 60 else { return nil }
            let top = ScreenGeometry.convertToCG(CGPoint(x: x, y: y)) // the flip is its own inverse
            return CGRect(x: top.x, y: top.y - h, width: w, height: h)
        }
    }
}

/// Pictures of whole displays at full resolution.
enum ScreenPicture {
    static func all(excluding windowID: CGWindowID? = nil) async -> [CGDirectDisplayID: CGImage] {
        if #available(macOS 14.0, *), let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) {
            var result: [CGDirectDisplayID: CGImage] = [:]
            let excluded = content.windows.filter { $0.windowID == windowID }
            for display in content.displays {
                let filter = SCContentFilter(display: display, excludingWindows: excluded)
                let config = SCStreamConfiguration()
                config.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
                config.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
                config.showsCursor = false
                config.captureResolution = .best
                result[display.displayID] = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            }
            if !result.isEmpty { return result }
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count = UInt32(0)
        CGGetActiveDisplayList(16, &ids, &count)
        var result: [CGDirectDisplayID: CGImage] = [:]
        for id in ids.prefix(Int(count)) {
            result[id] = CGWindowListCreateImage(CGDisplayBounds(id), windowID == nil ? .optionOnScreenOnly : .optionOnScreenBelowWindow,
                                                 windowID ?? kCGNullWindowID, [.bestResolution])
        }
        return result
    }
}

final class ScreenshotPanel: NSPanel {
    let canvas: ScreenshotCanvas

    init(screen: NSScreen, picture: CGImage?, windows: [CGRect]) {
        canvas = ScreenshotCanvas(frame: CGRect(origin: .zero, size: screen.frame.size))
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        canvas.picture = picture
        canvas.displayID = screen.displayID
        canvas.windows = windows.map { $0.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY).intersection(canvas.bounds) }
            .filter { !$0.isEmpty }
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        contentView = canvas
        makeFirstResponder(canvas)
    }

    override var canBecomeKey: Bool { true }
}

// MARK: - Drawing

enum ScreenshotInk: Int, CaseIterable, Identifiable {
    case pen, marker, arrow, box, blur
    var id: Int { rawValue }
    var icon: String { ["pencil.tip", "highlighter", "arrow.up.right", "rectangle", "drop.halffull"][rawValue] }
    var title: String { Localizer.string(["shot.pen", "shot.marker", "shot.arrow", "shot.box", "shot.blur"][rawValue]) }
}

struct ScreenshotMark {
    var ink: ScreenshotInk
    var color: NSColor
    var points: [CGPoint]

    var rect: CGRect {
        guard let a = points.first, let b = points.last else { return .zero }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Same code for the screen and the finished picture.
    func draw(in ctx: CGContext, blurred: CGImage?, bounds: CGRect) {
        guard let start = points.first, let end = points.last else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(4)
        switch ink {
        case .pen, .marker:
            if ink == .marker {
                ctx.setLineWidth(18)
                ctx.setStrokeColor(color.withAlphaComponent(0.4).cgColor)
            }
            let path = CGMutablePath()
            path.move(to: start)
            // Curves through the midpoints keep a fast stroke smooth.
            for i in 1..<max(points.count, 2) where i < points.count {
                let a = points[i - 1], b = points[i]
                path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
            }
            path.addLine(to: end)
            ctx.addPath(path)
            ctx.strokePath()
        case .arrow:
            let angle = atan2(end.y - start.y, end.x - start.x)
            let head = min(20, hypot(end.x - start.x, end.y - start.y) * 0.6)
            guard head > 1 else { return }
            ctx.move(to: start)
            ctx.addLine(to: CGPoint(x: end.x - cos(angle) * head * 0.7, y: end.y - sin(angle) * head * 0.7))
            ctx.strokePath()
            ctx.move(to: end)
            for side in [-0.45, 0.45] {
                ctx.addLine(to: CGPoint(x: end.x - cos(angle + side) * head, y: end.y - sin(angle + side) * head))
            }
            ctx.closePath()
            ctx.fillPath()
        case .box:
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: min(5, rect.width / 2), cornerHeight: min(5, rect.height / 2), transform: nil))
            ctx.strokePath()
        case .blur:
            guard let blurred else { return }
            ctx.clip(to: rect)
            ctx.interpolationQuality = .none
            ctx.draw(blurred, in: bounds)
        }
    }

    /// Reduced to coarse blocks, so the original can't be read back.
    static func blocks(from picture: CGImage) -> CGImage? {
        let input = CIImage(cgImage: picture)
        let scale = 1 / max(18, CGFloat(picture.width) / 110)
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return CIContext().createCGImage(small, from: small.extent.integral)
    }
}

/// Turns the selection and its marks into a picture, and reads text from it.
enum ScreenshotRenderer {
    static func image(from picture: CGImage, canvas: CGSize, selection: CGRect, marks: [ScreenshotMark]) -> CGImage? {
        let scale = CGFloat(picture.width) / canvas.width
        let width = Int((selection.width * scale).rounded()), height = Int((selection.height * scale).rounded())
        let space = picture.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard width > 0, height > 0, let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                                         space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -selection.minX, y: -selection.minY)
        let bounds = CGRect(origin: .zero, size: canvas)
        ctx.draw(picture, in: bounds)
        let blurred = marks.contains { $0.ink == .blur } ? ScreenshotMark.blocks(from: picture) : nil
        marks.forEach { $0.draw(in: ctx, blurred: blurred, bounds: bounds) }
        return ctx.makeImage()
    }

    static func text(in image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = Set((try? request.supportedRecognitionLanguages()) ?? [])
        let wanted = ["tr-TR", "en-US"].filter(supported.contains)
        if !wanted.isEmpty { request.recognitionLanguages = wanted }
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    static func png(_ image: CGImage, pointsWide: CGFloat) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = CGSize(width: pointsWide, height: pointsWide * CGFloat(image.height) / CGFloat(image.width))
        return rep.representation(using: .png, properties: [:])
    }

    /// Saves next to macOS's own screenshots and marks the file as one, so
    /// the shelf and clipboard history treat it the same way.
    static func save(_ png: Data, to folder: URL) throws -> URL {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "Augment \(format.string(from: Date()))"
        var url = folder.appendingPathComponent(name + ".png")
        var copy = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(name) \(copy).png")
            copy += 1
        }
        let hidden = folder.appendingPathComponent(".\(url.lastPathComponent)")
        try png.write(to: hidden)
        if let flag = try? PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0) {
            _ = flag.withUnsafeBytes { setxattr(hidden.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, flag.count, 0, 0) }
        }
        try FileManager.default.moveItem(at: hidden, to: url)
        return url
    }
}

// MARK: - Canvas

/// Covers one screen. Coordinates are the screen's points, origin bottom left.
final class ScreenshotCanvas: NSView, ObservableObject {
    var picture: CGImage? { didSet { blurred = nil; needsDisplay = true } }
    var displayID: CGDirectDisplayID?
    var windows: [CGRect] = []
    var onFinish: (() -> Void)?
    var onCopy: (() -> Void)?
    var onSelect: (() -> Void)?

    @Published var ink: ScreenshotInk = .pen
    @Published var color: NSColor = .systemRed
    @Published var message: String?
    @Published private(set) var marks: [ScreenshotMark] = []
    private(set) var selection: CGRect?
    private var isEditing = false
    private var isBusy = false
    private var dragStart: CGPoint?
    private var hovered: CGRect?
    private var blurred: CGImage?
    private var toolbar: NSView?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if let picture {
            ctx.interpolationQuality = .none
            ctx.draw(picture, in: bounds)
        }
        let focus = selection ?? hovered
        ctx.setFillColor(NSColor.black.withAlphaComponent(isEditing ? 0.5 : 0.3).cgColor)
        ctx.addRect(bounds)
        if let focus { ctx.addRect(focus) }
        ctx.fillPath(using: .evenOdd)
        // A fully clear pixel would let clicks fall through to the app below.
        if picture == nil, let focus {
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.01).cgColor)
            ctx.fill(focus)
        }
        guard let focus else { return }
        if isEditing {
            ctx.saveGState()
            ctx.clip(to: focus)
            marks.forEach { $0.draw(in: ctx, blurred: blurred, bounds: bounds) }
            ctx.restoreGState()
        }
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(focus.insetBy(dx: -0.75, dy: -0.75))
        if selection != nil && !isEditing { drawSize(of: focus) }
    }

    private func drawSize(of rect: CGRect) {
        let label = NSAttributedString(string: "\(Int(rect.width)) × \(Int(rect.height))", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white,
        ])
        let size = label.size()
        var origin = CGPoint(x: rect.minX, y: rect.minY - size.height - 12)
        if origin.y < 4 { origin.y = rect.minY + 8; origin.x += 8 }
        let box = CGRect(x: origin.x, y: origin.y, width: size.width + 14, height: size.height + 6)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        label.draw(at: CGPoint(x: box.minX + 7, y: box.minY + 3))
    }

    // MARK: Mouse

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        guard !isEditing, dragStart == nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        let window = windows.first { $0.contains(point) }
        if window != hovered { hovered = window; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        if hovered != nil { hovered = nil; needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        guard !isBusy else { return }
        let point = convert(event.locationInWindow, from: nil)
        if isEditing {
            guard let selection else { return }
            if selection.contains(point) {
                if ink == .blur { prepareBlur() }
                marks.append(ScreenshotMark(ink: ink, color: color, points: [point]))
                dragStart = point
            } else if marks.isEmpty, picture != nil, SharedPreferences.shared.screenshotFreezeEnabled {
                // Nothing drawn yet: choose a different area.
                isEditing = false
                removeToolbar()
                self.selection = nil
                hovered = nil
                dragStart = point
            }
        } else {
            dragStart = point
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        var point = convert(event.locationInWindow, from: nil)
        if isEditing, let index = marks.indices.last {
            if let selection {
                point.x = min(max(point.x, selection.minX), selection.maxX)
                point.y = min(max(point.y, selection.minY), selection.maxY)
            }
            if marks[index].ink == .pen || marks[index].ink == .marker {
                marks[index].points.append(point)
            } else {
                marks[index].points = [start, point]
            }
        } else {
            let rect = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                              width: abs(start.x - point.x), height: abs(start.y - point.y))
            selection = rect.intersection(bounds).integral
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard dragStart != nil else { return }
        dragStart = nil
        if isEditing {
            if let last = marks.last, last.points.count < 2, last.ink != .pen, last.ink != .marker { marks.removeLast() }
        } else {
            let chosen = selection.flatMap { min($0.width, $0.height) >= 8 ? $0 : nil } ?? hovered
            selection = chosen?.intersection(bounds)
            if selection != nil { startEditing() }
        }
        needsDisplay = true
    }

    override func rightMouseDown(with event: NSEvent) { onFinish?() }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case kVK_Escape: onFinish?()
        case kVK_Return, kVK_ANSI_KeypadEnter: copyPicture()
        default: break
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": copyPicture()
        case "s": save()
        case "z": undo()
        default: break
        }
        return true
    }

    // MARK: Editing

    func startEditing(with area: CGRect? = nil) {
        if let area { selection = area }
        isEditing = true
        hovered = nil
        onSelect?()
        guard picture == nil else { showToolbar(); return }
        // Live mode: take the picture now, without this overlay in it.
        isBusy = true
        let windowID = window.map { CGWindowID($0.windowNumber) }
        Task { @MainActor in
            let pictures = await ScreenPicture.all(excluding: windowID)
            isBusy = false
            guard let id = displayID, let image = pictures[id] else { NSSound.beep(); onFinish?(); return }
            picture = image
            showToolbar()
        }
    }

    func add(_ mark: ScreenshotMark) {
        if mark.ink == .blur { prepareBlur() }
        marks.append(mark)
        needsDisplay = true
    }

    private func prepareBlur() {
        if blurred == nil, let picture { blurred = ScreenshotMark.blocks(from: picture) }
    }

    func undo() {
        guard !marks.isEmpty else { return }
        marks.removeLast()
        needsDisplay = true
    }

    private func result() -> CGImage? {
        guard isEditing, let picture, let selection else { return nil }
        return ScreenshotRenderer.image(from: picture, canvas: bounds.size, selection: selection, marks: marks)
    }

    func copyPicture() {
        guard let image = result(), let selection, let png = ScreenshotRenderer.png(image, pointsWide: selection.width) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(png, forType: .png)
        onFinish?()
        onCopy?()
    }

    func save() {
        guard let image = result(), let selection, let png = ScreenshotRenderer.png(image, pointsWide: selection.width) else { return }
        do {
            _ = try ScreenshotRenderer.save(png, to: ScreenshotShelfWatcher.screenshotFolder)
            onFinish?()
        } catch {
            say(Localizer.string("shot.save_failed"))
        }
    }

    func copyText() {
        guard let picture, let selection, !isBusy,
              let image = ScreenshotRenderer.image(from: picture, canvas: bounds.size, selection: selection, marks: []) else { return }
        isBusy = true
        Task { @MainActor in
            let text = await Task.detached { ScreenshotRenderer.text(in: image) }.value
            isBusy = false
            if !text.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            say(Localizer.string(text.isEmpty ? "shot.text_none" : "shot.text_done"))
        }
    }

    private func say(_ text: String) {
        message = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            if self?.message == text { self?.message = nil }
        }
    }

    // MARK: Toolbar

    private func removeToolbar() {
        toolbar?.removeFromSuperview()
        toolbar = nil
    }

    private func showToolbar() {
        removeToolbar()
        guard let selection else { return }
        let host = NSHostingView(rootView: ScreenshotToolbar(canvas: self))
        host.sizingOptions = [.intrinsicContentSize]
        let size = host.fittingSize
        var origin = CGPoint(x: selection.midX - size.width / 2, y: selection.minY - size.height - 10)
        if origin.y < 8 { origin.y = selection.maxY + 10 }
        if origin.y + size.height > bounds.maxY - 34 { origin.y = selection.minY + 14 }
        origin.x = min(max(origin.x, 8), bounds.maxX - size.width - 8)
        host.frame = CGRect(origin: origin, size: size)
        host.appearance = NSAppearance(named: .darkAqua)
        addSubview(host)
        toolbar = host
        needsDisplay = true
    }
}

struct ScreenshotToolbar: View {
    @ObservedObject var canvas: ScreenshotCanvas
    private let colors: [NSColor] = [.systemRed, .systemYellow, .systemGreen, .systemBlue, .white, .black]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(ScreenshotInk.allCases) { ink in
                button(ink.icon, ink.title, selected: canvas.ink == ink) { canvas.ink = ink }
            }
            divider
            ForEach(colors, id: \.self) { color in
                Button { canvas.color = color } label: {
                    Circle().fill(Color(nsColor: color)).frame(width: 15, height: 15)
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                        .padding(3)
                        .overlay(Circle().strokeBorder(.white, lineWidth: canvas.color == color ? 2 : 0))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(color.accessibilityName)
            }
            divider
            button("arrow.uturn.backward", Localizer.string("shot.undo") + " · ⌘Z") { canvas.undo() }
                .disabled(canvas.marks.isEmpty)
                .opacity(canvas.marks.isEmpty ? 0.4 : 1)
            button("text.viewfinder", Localizer.string("shot.text")) { canvas.copyText() }
            divider
            button("xmark", Localizer.string("shot.close") + " · Esc") { canvas.onFinish?() }
            button("square.and.arrow.down", Localizer.string("shot.save") + " · ⌘S") { canvas.save() }
            Button { canvas.copyPicture() } label: {
                Label(Localizer.string("shot.copy"), systemImage: "doc.on.doc")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Capsule().fill(Color.accentColor))
            }
            .buttonStyle(.plain)
            .help(Localizer.string("shot.copy") + " · ⏎")
        }
        .fixedSize()
        .opacity(canvas.message == nil ? 1 : 0)
        .overlay { if let message = canvas.message { Text(message).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white) } }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .modifier(ScreenshotToolbarBackground())
        .padding(2)
        .animation(.easeOut(duration: 0.15), value: canvas.message)
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 18).padding(.horizontal, 4)
    }

    private func button(_ icon: String, _ title: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(selected ? 0.24 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ScreenshotToolbarBackground: ViewModifier {
    func body(content: Content) -> some View {
        // Dark enough to stay readable over any picture.
        content
            .background(Capsule().fill(.black.opacity(0.72)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.75))
    }
}
