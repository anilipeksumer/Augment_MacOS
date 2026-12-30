import AppKit
import SwiftUI

// The animated picture at the top of every Settings page. Each scene is a
// pure function of time (0...1), drawn with plain shapes: no video files, no
// state, and nothing runs while Settings is closed or in the background.

/// What the stage is showing; rows change it when pointed at.
@MainActor
final class DemoStageModel: ObservableObject {
    @Published var feature: String?
}

enum DemoScene: String, CaseIterable {
    case previews, dockClick, dockScroll, dockLock
    case switcher, snap, layouts, desktop, arrange, color
    case cutPaste, enter, goUp, newFile, folderPeek
    case notch, music, shelf, battery, meeting
    case clipboard, screenshot, sound, brightness, awake

    /// The scene for a feature's text key.
    static func scene(for feature: String) -> DemoScene? {
        switch feature {
        case "set.previews", "set.buttons", "set.close_x", "set.force_quit", "set.all_actions", "set.space",
             "set.middle", "set.drag", "set.hide_empty": return .previews
        case "set.dockclick": return .dockClick
        case "set.dockscroll": return .dockScroll
        case "set.dock_lock": return .dockLock
        case "set.switcher": return .switcher
        case "set.snap": return .snap
        case "set.snap_more", "set.layouts": return .layouts
        case "set.desktop": return .desktop
        case "set.arrangements": return .arrange
        case "set.color": return .color
        case "set.cut", "set.paste_image": return .cutPaste
        case "set.enter", "set.f2": return .enter
        case "set.backspace", "set.blank_click", "set.middle_tab": return .goUp
        case "set.new_file", "set.path": return .newFile
        case "set.folder_ql", "set.folder_warning": return .folderPeek
        case "set.notch_on", "set.notch_glass", "set.note", "set.mirror", "set.date", "set.awake_button": return .notch
        case "set.music": return .music
        case "set.shelf", "set.shots": return .shelf
        case "set.battery": return .battery
        case "set.meetings": return .meeting
        case "set.clip_panel", "set.clip_notch", "set.clip_shots", "set.shots_clip": return .clipboard
        case "set.shot_tool", "set.shot_freeze": return .screenshot
        case "set.output", "set.mixer", "set.headphones": return .sound
        case "set.keys", "set.schedule": return .brightness
        case "set.awake", "set.screen_off", "set.lid": return .awake
        default: return nil
        }
    }

    var seconds: Double {
        switch self {
        case .snap, .layouts, .screenshot: return 7
        case .switcher, .cutPaste, .clipboard: return 6
        default: return 5
        }
    }
}

struct DemoStage: View {
    static let height: CGFloat = 188
    static let canvas = CGSize(width: 560, height: height)

    let feature: String
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @State private var start = Date()
    /// Set after two and a half rounds, which ends on the telling moment.
    @State private var isDone = false

    private var scene: DemoScene { .scene(for: feature) ?? .previews }
    private var isPaused: Bool { isDone || reduceMotion || (activeState == .inactive && !SettingsPreview.playsAlways) || SettingsPreview.demoTime != nil }

    var body: some View {
        ZStack {
            DemoWallpaper(tint: tint)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: isPaused)) { context in
                let t = isPaused ? SettingsPreview.demoTime ?? 0.5
                    : (context.date.timeIntervalSince(start) / scene.seconds).truncatingRemainder(dividingBy: 1)
                DemoCanvas(scene: scene, t: max(0, t))
            }
            .frame(width: Self.canvas.width, height: Self.canvas.height)
            .id(scene)
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .shadow(color: tint.opacity(0.22), radius: 14, y: 6)
        .animation(.easeOut(duration: 0.25), value: feature)
        .task(id: "\(feature)\(activeState == .inactive)") {
            start = Date()
            isDone = false
            try? await Task.sleep(nanoseconds: UInt64(scene.seconds * 2.5 * 1_000_000_000))
            if !Task.isCancelled { isDone = true }
        }
        .accessibilityHidden(true)
    }
}

private struct DemoWallpaper: View {
    let tint: Color
    var body: some View {
        ZStack {
            LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .background(Color(red: 0.08, green: 0.09, blue: 0.2))
            RadialGradient(colors: [.white.opacity(0.4), .clear], center: UnitPoint(x: 0.12, y: 0.1), startRadius: 0, endRadius: 260)
            RadialGradient(colors: [Color(red: 0.1, green: 0.05, blue: 0.35).opacity(0.7), .clear], center: UnitPoint(x: 0.9, y: 1.05),
                           startRadius: 0, endRadius: 320)
        }
    }
}

// MARK: - Time helpers

/// 0 before `a`, 1 after `b`, eased in between.
private func ramp(_ t: Double, _ a: Double, _ b: Double) -> CGFloat {
    let x = min(max((t - a) / (b - a), 0), 1)
    return CGFloat(x * x * (3 - 2 * x))
}

/// Rises between a and b, falls between c and d.
private func bump(_ t: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> CGFloat {
    ramp(t, a, b) - ramp(t, c, d)
}

private func mix(_ a: CGFloat, _ b: CGFloat, _ p: CGFloat) -> CGFloat { a + (b - a) * p }
private func mix(_ a: CGPoint, _ b: CGPoint, _ p: CGFloat) -> CGPoint { CGPoint(x: mix(a.x, b.x, p), y: mix(a.y, b.y, p)) }
private func mix(_ a: CGRect, _ b: CGRect, _ p: CGFloat) -> CGRect {
    CGRect(x: mix(a.minX, b.minX, p), y: mix(a.minY, b.minY, p), width: mix(a.width, b.width, p), height: mix(a.height, b.height, p))
}

private extension View {
    func place(_ rect: CGRect) -> some View {
        frame(width: max(rect.width, 0), height: max(rect.height, 0)).position(x: rect.midX, y: rect.midY)
    }
    func at(_ x: CGFloat, _ y: CGFloat) -> some View { position(x: x, y: y) }
}

// MARK: - Props

private struct MiniWindow: View {
    var tint: Color = .blue
    var active = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill(active ? $0 : .gray.opacity(0.5)).frame(width: 5, height: 5) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 12)
            .background(Color(white: 0.9))
            GeometryReader { geo in
                HStack(alignment: .top, spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(tint.opacity(0.28)).frame(width: geo.size.width * 0.26)
                    VStack(alignment: .leading, spacing: 5) {
                        RoundedRectangle(cornerRadius: 3).fill(tint.gradient).frame(height: max(geo.size.height * 0.34, 4))
                        Capsule().fill(.black.opacity(0.13)).frame(height: 4)
                        Capsule().fill(.black.opacity(0.13)).frame(width: geo.size.width * 0.38, height: 4)
                        Spacer(minLength: 0)
                    }
                }
                .padding(6)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                .clipped()
            }
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.black.opacity(0.16)).padding(-1).offset(y: 3))
    }
}

private struct MiniPanel: View {
    var radius: CGFloat = 12
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color(white: 0.1).opacity(0.78))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 0.75))
            .background(RoundedRectangle(cornerRadius: radius + 1, style: .continuous).fill(.black.opacity(0.16)).padding(-1).offset(y: 3))
    }
}

private struct MiniDock: View {
    static let colors: [Color] = [.blue, .orange, .green, .pink, .indigo]
    static let y: CGFloat = 164
    static func x(_ index: Int) -> CGFloat { 280 + CGFloat(index - 2) * 40 }
    var raised: Int?
    var amount: CGFloat = 0

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.white.opacity(0.26))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 0.75))
                .frame(width: 212, height: 40).at(280, Self.y)
            ForEach(0..<5, id: \.self) { i in
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Self.colors[i].gradient)
                    .overlay(Image(systemName: ["safari.fill", "music.note", "message.fill", "photo.fill", "folder.fill"][i])
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white))
                    .frame(width: 30, height: 30)
                    .scaleEffect(raised == i ? 1 + 0.18 * amount : 1, anchor: .bottom)
                    .at(Self.x(i), Self.y)
            }
        }
    }
}

private struct MiniCursor: View {
    var pressed: CGFloat = 0
    var body: some View {
        ZStack {
            Circle().strokeBorder(.white.opacity(0.9), lineWidth: 2).frame(width: 22, height: 22)
                .scaleEffect(0.5 + pressed * 0.7).opacity(Double(pressed)).offset(x: -5, y: -7)
            Image(systemName: "cursorarrow").font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 1.5, y: 1)
                .scaleEffect(1 - pressed * 0.12)
        }
    }
}

private struct MiniKeys: View {
    let keys: [String]
    var pressed: CGFloat = 0
    var body: some View {
        HStack(spacing: 5) {
            ForEach(keys, id: \.self) { key in
                Text(key).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 26, minHeight: 25)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(white: 0.12).opacity(0.85)))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.3 + 0.6 * pressed), lineWidth: 1))
                    .offset(y: pressed * 2)
                    .scaleEffect(1 - pressed * 0.06)
            }
        }
        .fixedSize()
    }
}

private struct MiniFile: View {
    var icon = "doc.fill"
    var color: Color = .white
    var name = ""
    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 26)).foregroundStyle(color)
            if !name.isEmpty { Text(name).font(.system(size: 9, weight: .medium)).foregroundStyle(.white) }
        }
        .fixedSize()
    }
}

/// A Finder-like folder window with a dark body.
private struct MiniFolder: View {
    let title: String
    var highlight: CGFloat = 0
    var body: some View {
        ZStack(alignment: .top) {
            MiniPanel(radius: 11)
            RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.7 * highlight), lineWidth: 1.5)
            HStack(spacing: 5) {
                Image(systemName: "folder.fill").font(.system(size: 9)).foregroundStyle(.cyan)
                Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
            }
            .padding(.top, 8)
        }
    }
}

// MARK: - Scenes

struct DemoCanvas: View {
    let scene: DemoScene
    let t: Double

    var body: some View {
        ZStack {
            switch scene {
            case .previews: previews
            case .dockClick: dockClick
            case .dockScroll: dockScroll
            case .dockLock: dockLock
            case .switcher: switcher
            case .snap: snap
            case .layouts: layouts
            case .desktop: desktop
            case .arrange: arrange
            case .color: color
            case .cutPaste: cutPaste
            case .enter: enter
            case .goUp: goUp
            case .newFile: newFile
            case .folderPeek: folderPeek
            case .notch: notch
            case .music: music
            case .shelf: shelf
            case .battery: battery
            case .meeting: meeting
            case .clipboard: clipboard
            case .screenshot: screenshot
            case .sound: sound
            case .brightness: brightness
            case .awake: awake
            }
        }
        .frame(width: DemoStage.canvas.width, height: DemoStage.canvas.height)
        .environment(\.colorScheme, .light)
    }

    // Dock

    private var previews: some View {
        let hover = bump(t, 0.1, 0.24, 0.84, 0.94), show = bump(t, 0.24, 0.36, 0.86, 0.94)
        let toWindow = ramp(t, 0.46, 0.6), press = bump(t, 0.62, 0.66, 0.66, 0.72)
        return ZStack {
            MiniDock(raised: 0, amount: hover)
            ZStack {
                MiniPanel().place(CGRect(x: 96, y: 22, width: 208, height: 112))
                MiniWindow(tint: .blue).place(CGRect(x: 106, y: 44, width: 90, height: 74))
                MiniWindow(tint: .teal).place(CGRect(x: 204, y: 44, width: 90, height: 74))
                RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white, lineWidth: 2 * toWindow)
                    .place(CGRect(x: 202, y: 42, width: 94, height: 78))
            }
            .scaleEffect(0.86 + 0.14 * show, anchor: UnitPoint(x: 0.36, y: 0.8)).opacity(Double(show))
            MiniCursor(pressed: press).position(mix(mix(CGPoint(x: 400, y: 70), CGPoint(x: 206, y: 168), ramp(t, 0.04, 0.22)),
                                                    CGPoint(x: 256, y: 92), toWindow))
        }
    }

    private var dockClick: some View {
        let down = bump(t, 0.26, 0.42, 0.66, 0.82)
        let open = CGRect(x: 180, y: 16, width: 200, height: 112), small = CGRect(x: MiniDock.x(3) - 12, y: 152, width: 24, height: 18)
        return ZStack {
            MiniWindow(tint: .pink).place(mix(open, small, down)).opacity(Double(1 - ramp(Double(down), 0.75, 1)))
            MiniDock(raised: 3, amount: bump(t, 0.12, 0.2, 0.9, 0.98))
            MiniCursor(pressed: bump(t, 0.2, 0.24, 0.26, 0.32) + bump(t, 0.6, 0.64, 0.66, 0.72))
                .position(mix(CGPoint(x: 430, y: 90), CGPoint(x: MiniDock.x(3) + 6, y: 170), bump(t, 0.02, 0.18, 0.86, 0.98)))
        }
    }

    private var dockScroll: some View {
        let hidden = bump(t, 0.24, 0.36, 0.64, 0.76)
        return ZStack {
            MiniWindow(tint: .green).place(CGRect(x: 180, y: 16, width: 200, height: 112))
                .opacity(Double(1 - hidden)).scaleEffect(1 - 0.08 * hidden, anchor: .bottom)
            MiniDock(raised: 2, amount: 1)
            MiniCursor().at(MiniDock.x(2) + 6, 170)
            VStack(spacing: 3) {
                Image(systemName: "chevron.up").opacity(t > 0.55 && t < 0.8 ? 1 : 0.35)
                RoundedRectangle(cornerRadius: 9).strokeBorder(.white, lineWidth: 2).frame(width: 18, height: 28)
                    .overlay(Capsule().fill(.white).frame(width: 3, height: 7)
                        .offset(y: -4 + 8 * bump(t, 0.16, 0.3, 0.56, 0.7)))
                Image(systemName: "chevron.down").opacity(t > 0.14 && t < 0.4 ? 1 : 0.35)
            }
            .font(.system(size: 10, weight: .bold)).foregroundStyle(.white).at(424, 150)
        }
    }

    private var dockLock: some View {
        let try2 = bump(t, 0.2, 0.42, 0.7, 0.9), locked = bump(t, 0.42, 0.5, 0.7, 0.78)
        return ZStack {
            ForEach(0..<2, id: \.self) { i in
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(white: 0.1).opacity(0.55))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(i == 0 ? 0.9 : 0.35), lineWidth: 2))
                    .place(CGRect(x: 66 + CGFloat(i) * 224, y: 26, width: 204, height: 128))
            }
            Capsule().fill(.white.opacity(0.75)).frame(width: 96, height: 12).at(168, 142)
            Image(systemName: "lock.fill").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
                .scaleEffect(1 + 0.25 * locked).at(168, 84)
            Image(systemName: "nosign").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                .opacity(Double(locked)).at(392, 84)
            MiniCursor().position(mix(CGPoint(x: 200, y: 120), CGPoint(x: 396, y: 142), try2))
        }
    }

    // Windows

    private var switcher: some View {
        let show = bump(t, 0.06, 0.14, 0.86, 0.94)
        let step = ramp(t, 0.26, 0.32) + ramp(t, 0.44, 0.5) + ramp(t, 0.62, 0.68)
        let press = bump(t, 0.24, 0.27, 0.29, 0.33) + bump(t, 0.42, 0.45, 0.47, 0.51) + bump(t, 0.6, 0.63, 0.65, 0.69)
        return ZStack {
            ZStack {
                MiniPanel(radius: 16).place(CGRect(x: 56, y: 24, width: 448, height: 104))
                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(0.24))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(0.8), lineWidth: 1.5))
                    .place(CGRect(x: 66 + step * 108, y: 34, width: 104, height: 84))
                ForEach(0..<4, id: \.self) { i in
                    MiniWindow(tint: MiniDock.colors[i]).place(CGRect(x: 74 + CGFloat(i) * 108, y: 44, width: 88, height: 64))
                }
            }
            .scaleEffect(0.94 + 0.06 * show).opacity(Double(show))
            MiniKeys(keys: ["⌥", "Tab"], pressed: press).at(280, 156)
        }
    }

    private var snap: some View {
        let free = CGRect(x: 190, y: 40, width: 180, height: 100), left = CGRect(x: 14, y: 12, width: 262, height: 164)
        let right = CGRect(x: 284, y: 12, width: 262, height: 164), full = CGRect(x: 14, y: 12, width: 532, height: 164)
        let rect = mix(mix(mix(mix(free, left, ramp(t, 0.14, 0.22)), right, ramp(t, 0.36, 0.44)), full, ramp(t, 0.58, 0.66)), free, ramp(t, 0.84, 0.92))
        let key = t < 0.3 ? "←" : t < 0.52 ? "→" : t < 0.78 ? "↑" : "↓"
        let press = bump(t, 0.1, 0.13, 0.16, 0.2) + bump(t, 0.32, 0.35, 0.38, 0.42) + bump(t, 0.54, 0.57, 0.6, 0.64) + bump(t, 0.8, 0.83, 0.86, 0.9)
        return ZStack {
            MiniWindow(tint: .cyan).place(rect)
            MiniKeys(keys: ["⌘", key], pressed: press).at(280, 160)
        }
    }

    private var layouts: some View {
        let a = ramp(t, 0.3, 0.42), back = ramp(t, 0.86, 0.95), p = a - back
        let show = bump(t, 0.06, 0.14, 0.28, 0.36)
        let targets = [CGRect(x: 14, y: 12, width: 262, height: 164), CGRect(x: 284, y: 12, width: 262, height: 78), CGRect(x: 284, y: 98, width: 262, height: 78)]
        let starts = [CGRect(x: 90, y: 30, width: 170, height: 100), CGRect(x: 190, y: 50, width: 170, height: 100), CGRect(x: 300, y: 34, width: 170, height: 100)]
        return ZStack {
            ForEach(0..<3, id: \.self) { i in
                MiniWindow(tint: [.cyan, .orange, .pink][i]).place(mix(starts[i], targets[i], p))
            }
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { i in
                    HStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 2).fill(.white.opacity(i == 1 ? 1 : 0.4)).frame(width: i == 2 ? 10 : 17)
                        if i == 1 {
                            VStack(spacing: 2) { RoundedRectangle(cornerRadius: 2); RoundedRectangle(cornerRadius: 2) }.foregroundStyle(.white).frame(width: 17)
                        } else {
                            RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.4)).frame(width: i == 2 ? 24 : 17)
                        }
                    }
                    .frame(height: 26)
                }
            }
            .padding(12).background(MiniPanel()).scaleEffect(0.85 + 0.15 * show).opacity(Double(show)).at(280, 92)
        }
    }

    private var desktop: some View {
        let away = bump(t, 0.2, 0.36, 0.66, 0.82)
        let rects = [CGRect(x: 60, y: 24, width: 180, height: 104), CGRect(x: 200, y: 44, width: 180, height: 104), CGRect(x: 330, y: 20, width: 170, height: 100)]
        return ZStack {
            ForEach(0..<3, id: \.self) { i in
                MiniWindow(tint: [.orange, .cyan, .indigo][i])
                    .place(mix(rects[i], CGRect(x: MiniDock.x(i + 1) - 10, y: 154, width: 20, height: 14), away))
                    .opacity(Double(1 - ramp(Double(away), 0.75, 1)))
            }
            MiniDock()
            MiniKeys(keys: ["⌘", "D"], pressed: bump(t, 0.15, 0.18, 0.21, 0.25) + bump(t, 0.61, 0.64, 0.67, 0.71)).at(496, 162)
        }
    }

    private var arrange: some View {
        let p = bump(t, 0.28, 0.42, 0.88, 0.98)
        let starts = [CGRect(x: 210, y: 30, width: 190, height: 110), CGRect(x: 60, y: 60, width: 170, height: 96), CGRect(x: 350, y: 14, width: 150, height: 90)]
        let targets = [CGRect(x: 14, y: 12, width: 316, height: 164), CGRect(x: 338, y: 12, width: 208, height: 78), CGRect(x: 338, y: 98, width: 208, height: 78)]
        return ZStack {
            ForEach(0..<3, id: \.self) { i in
                MiniWindow(tint: [.blue, .green, .orange][i]).place(mix(starts[i], targets[i], p))
            }
            MiniKeys(keys: ["⌃", "⌥", "1"], pressed: bump(t, 0.2, 0.24, 0.27, 0.32)).at(280, 158)
        }
    }

    private var color: some View {
        let p = ramp(t, 0.12, 0.44), copied = bump(t, 0.54, 0.6, 0.92, 0.98)
        let swatches: [Color] = [Color(red: 0.2, green: 0.4, blue: 0.8), .teal, Color(red: 1, green: 0.42, blue: 0.36)]
        let point = mix(CGPoint(x: 176, y: 74), CGPoint(x: 384, y: 74), p)
        return ZStack {
            MiniPanel(radius: 14).place(CGRect(x: 100, y: 18, width: 360, height: 112))
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(swatches[i]).place(CGRect(x: 114 + CGFloat(i) * 112, y: 32, width: 108, height: 84))
            }
            Circle().fill(swatches[p < 0.24 ? 0 : p < 0.76 ? 1 : 2])
                .overlay(Circle().strokeBorder(.white, lineWidth: 4))
                .overlay(Rectangle().strokeBorder(.white, lineWidth: 1.5).frame(width: 9, height: 9))
                .frame(width: 58, height: 58)
                .scaleEffect(1 - 0.1 * bump(t, 0.48, 0.51, 0.53, 0.58))
                .position(point)
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 4).fill(swatches[2]).frame(width: 18, height: 18)
                Text("#FF6B5C").font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(.white)
            }
            .padding(.horizontal, 12).frame(height: 32).background(MiniPanel(radius: 10)).fixedSize()
            .scaleEffect(0.85 + 0.15 * copied).opacity(Double(copied)).at(384, 154)
            MiniKeys(keys: ["⌃", "⌥", "C"], pressed: bump(t, 0.04, 0.07, 0.1, 0.14)).at(176, 156)
        }
    }

    // Finder

    private var cutPaste: some View {
        let move = ramp(t, 0.48, 0.62), cut = ramp(t, 0.2, 0.26)
        return ZStack {
            MiniFolder(title: "A", highlight: 1 - ramp(t, 0.36, 0.44)).place(CGRect(x: 54, y: 20, width: 200, height: 128))
            MiniFolder(title: "B", highlight: ramp(t, 0.36, 0.44)).place(CGRect(x: 306, y: 20, width: 200, height: 128))
            MiniFile(icon: "photo.fill", color: .mint).at(110, 92)
            MiniFile(icon: "doc.text.fill").opacity(Double(1 - 0.55 * cut * (1 - move)))
                .position(mix(CGPoint(x: 194, y: 92), CGPoint(x: 406, y: 92), move)).offset(y: -34 * sin(.pi * move))
                .opacity(1 - Double(ramp(t, 0.92, 0.99)))
            MiniKeys(keys: ["⌘", "X"], pressed: bump(t, 0.16, 0.19, 0.22, 0.26)).at(154, 166)
            MiniKeys(keys: ["⌘", "V"], pressed: bump(t, 0.42, 0.45, 0.48, 0.52)).at(406, 166)
        }
    }

    private var enter: some View {
        let open = bump(t, 0.34, 0.48, 0.84, 0.94)
        return ZStack {
            RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.24)).frame(width: 62, height: 58).at(150, 84)
            MiniFile(icon: "doc.text.fill").at(150, 84)
            MiniWindow(tint: .green).place(mix(CGRect(x: 130, y: 66, width: 40, height: 36), CGRect(x: 250, y: 18, width: 240, height: 142), open))
                .opacity(Double(ramp(Double(open), 0.02, 0.25)))
            MiniKeys(keys: ["⏎"], pressed: bump(t, 0.24, 0.28, 0.32, 0.38)).at(150, 144)
        }
    }

    private var goUp: some View {
        let up = bump(t, 0.36, 0.48, 0.88, 0.96)
        return ZStack {
            MiniFolder(title: up > 0.5 ? "Projeler" : "Projeler › 2026").place(CGRect(x: 130, y: 16, width: 300, height: 156))
            HStack(spacing: 34) {
                MiniFile(icon: "doc.fill"); MiniFile(icon: "photo.fill", color: .mint); MiniFile(icon: "doc.text.fill")
            }
            .opacity(Double(1 - ramp(Double(up), 0, 0.5))).offset(x: 40 * up).at(280, 86)
            HStack(spacing: 34) {
                MiniFile(icon: "folder.fill", color: .cyan, name: "2025"); MiniFile(icon: "folder.fill", color: .cyan, name: "2026")
            }
            .opacity(Double(ramp(Double(up), 0.5, 1))).offset(x: -40 * (1 - up)).at(280, 90)
            MiniCursor(pressed: bump(t, 0.2, 0.23, 0.24, 0.27) + bump(t, 0.28, 0.31, 0.32, 0.37)).position(mix(CGPoint(x: 460, y: 60), CGPoint(x: 380, y: 140), ramp(t, 0.04, 0.18)))
        }
    }

    private var newFile: some View {
        let show = bump(t, 0.18, 0.26, 0.52, 0.58), made = bump(t, 0.56, 0.68, 0.92, 0.98)
        return ZStack {
            MiniFolder(title: "Finder").place(CGRect(x: 90, y: 16, width: 380, height: 156))
            MiniFile(icon: "folder.fill", color: .cyan).at(150, 84)
            MiniFile(icon: "doc.badge.plus", color: .white).scaleEffect(0.4 + 0.6 * made).opacity(Double(made)).at(224, 84)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(0..<4, id: \.self) { i in
                    HStack(spacing: 6) {
                        Image(systemName: ["doc.badge.plus", "link", "terminal", "scissors"][i]).font(.system(size: 9)).frame(width: 12)
                        Capsule().frame(width: [62, 46, 70, 38][i], height: 4)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.white).padding(.horizontal, 6).frame(height: 17)
                    .background(RoundedRectangle(cornerRadius: 4).fill(i == 0 && t > 0.34 ? Color.accentColor : .clear))
                }
            }
            .padding(6).frame(width: 124).background(MiniPanel(radius: 9)).opacity(Double(show)).scaleEffect(0.92 + 0.08 * show, anchor: .topLeading).at(356, 100)
            MiniCursor(pressed: bump(t, 0.14, 0.17, 0.18, 0.22) + bump(t, 0.46, 0.49, 0.5, 0.54))
                .position(mix(CGPoint(x: 300, y: 56), CGPoint(x: 330, y: 74), ramp(t, 0.28, 0.4)))
        }
    }

    private var folderPeek: some View {
        let open = bump(t, 0.28, 0.42, 0.84, 0.94)
        return ZStack {
            MiniFile(icon: "folder.fill", color: .cyan).scaleEffect(1.5).at(140, 80)
            ZStack {
                MiniPanel()
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(44)), count: 4), spacing: 12) {
                    ForEach(0..<8, id: \.self) { i in
                        MiniFile(icon: ["photo.fill", "doc.fill", "folder.fill", "film.fill"][i % 4], color: [Color.mint, .white, .cyan, .pink][i % 4])
                            .opacity(Double(ramp(t, 0.36 + Double(i) * 0.02, 0.44 + Double(i) * 0.02)))
                    }
                }
            }
            .place(CGRect(x: 240, y: 20, width: 250, height: 136)).scaleEffect(0.7 + 0.3 * open, anchor: .leading).opacity(Double(open))
            MiniKeys(keys: ["␣"], pressed: bump(t, 0.18, 0.22, 0.26, 0.32)).at(140, 140)
        }
    }

    // Notch

    /// The menu bar with the notch at a given openness.
    private func notchShell<Inside: View>(_ open: CGFloat, height: CGFloat = 126, @ViewBuilder inside: () -> Inside) -> some View {
        let width = mix(116, 330, open), tall = mix(20, height, open)
        return ZStack(alignment: .top) {
            Rectangle().fill(.black.opacity(0.16)).frame(width: 760, height: 20)
            ZStack(alignment: .top) {
                NotchShape(shoulder: 8 * open, corner: mix(8, 20, open))
                    .fill(LinearGradient(colors: [.black, .black.opacity(1 - 0.35 * open)], startPoint: .center, endPoint: .bottom))
                    .overlay(NotchShape(shoulder: 8 * open, corner: mix(8, 20, open))
                        .stroke(LinearGradient(colors: [.clear, .white.opacity(0.35 * open)], startPoint: .center, endPoint: .bottom), lineWidth: 1))
                inside().frame(width: 330, height: height).opacity(Double(ramp(Double(open), 0.55, 1)))
            }
            .frame(width: width, height: tall, alignment: .top)
            .clipped()
        }
        .frame(width: 560, height: 188, alignment: .top)
    }

    private var tune: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinearGradient(colors: [.pink, .orange], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Image(systemName: "music.note").foregroundStyle(.white)).frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 7) {
                Capsule().fill(.white.opacity(0.9)).frame(width: 110, height: 6)
                Capsule().fill(.white.opacity(0.4)).frame(width: 70, height: 5)
                Capsule().fill(.white.opacity(0.2)).frame(width: 190, height: 4)
                    .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 40 + 110 * CGFloat(t), height: 4) }
            }
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule().fill(.pink).frame(width: 3, height: 7 + 13 * abs(sin(CGFloat(t) * .pi * (9 + CGFloat(i) * 3))))
                }
            }
            .frame(height: 22, alignment: .bottom)
        }
    }

    private var notch: some View {
        let open = bump(t, 0.2, 0.32, 0.8, 0.92)
        return ZStack {
            notchShell(open) {
                VStack(spacing: 12) {
                    tune
                    HStack(spacing: 8) {
                        ForEach(0..<3, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.12))
                                .overlay(Image(systemName: ["sun.max.fill", "speaker.wave.2.fill", "cup.and.saucer.fill"][i])
                                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)))
                                .frame(height: 26)
                        }
                    }
                    .padding(.horizontal, 22)
                }
                .padding(.top, 18)
            }
            MiniCursor().position(mix(CGPoint(x: 400, y: 150), CGPoint(x: 296, y: 16), bump(t, 0.04, 0.2, 0.74, 0.88)))
        }
    }

    private var music: some View {
        ZStack {
            notchShell(1, height: 128) {
                VStack(spacing: 12) {
                    tune
                    HStack(spacing: 26) {
                        Image(systemName: "backward.fill")
                        Image(systemName: t > 0.45 && t < 0.7 ? "play.fill" : "pause.fill").font(.system(size: 20))
                            .scaleEffect(1 - 0.15 * (bump(t, 0.42, 0.44, 0.46, 0.5) + bump(t, 0.67, 0.69, 0.71, 0.75)))
                        Image(systemName: "forward.fill")
                    }
                    .font(.system(size: 14)).foregroundStyle(.white)
                }
                .padding(.top, 20)
            }
            MiniCursor(pressed: bump(t, 0.41, 0.44, 0.46, 0.51) + bump(t, 0.66, 0.69, 0.71, 0.76))
                .position(mix(CGPoint(x: 410, y: 160), CGPoint(x: 288, y: 112), bump(t, 0.12, 0.34, 0.84, 0.98)))
        }
    }

    private var shelf: some View {
        let open = bump(t, 0.22, 0.34, 0.84, 0.94), drop = ramp(t, 0.12, 0.5)
        return ZStack {
            notchShell(open, height: 104) {
                HStack(spacing: 14) {
                    ForEach(0..<4, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(.white.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .overlay { if i == 0 { MiniFile(icon: "doc.fill") } else if i == 1 { MiniFile(icon: "film.fill", color: .pink) } }
                            .frame(width: 56, height: 56)
                    }
                }
                .padding(.top, 16)
            }
            MiniFile(icon: "photo.fill", color: .mint).opacity(Double(bump(t, 0.02, 0.06, 0.84, 0.9)))
                .position(mix(CGPoint(x: 460, y: 150), CGPoint(x: 316, y: 60), drop))
            MiniCursor(pressed: bump(t, 0.08, 0.12, 0.5, 0.54)).position(mix(mix(CGPoint(x: 468, y: 160), CGPoint(x: 324, y: 70), drop), CGPoint(x: 420, y: 160), ramp(t, 0.6, 0.8)))
        }
    }

    private var battery: some View {
        let show = bump(t, 0.2, 0.3, 0.8, 0.9), plug = ramp(t, 0.06, 0.2)
        return ZStack {
            notchShell(0) { EmptyView() }
            HStack(spacing: 5) {
                Image(systemName: "bolt.fill").foregroundStyle(.green)
                Text("\(64 + Int(10 * ramp(t, 0.3, 0.8)))%").monospacedDigit().foregroundStyle(.white)
            }
            .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).frame(height: 20)
            .background(Capsule().fill(.black)).scaleEffect(0.7 + 0.3 * show, anchor: .trailing).opacity(Double(show)).at(176, 10)
            Image(systemName: "laptopcomputer").font(.system(size: 84, weight: .light)).foregroundStyle(.white).at(300, 108)
            Image(systemName: "powerplug.fill").font(.system(size: 24)).foregroundStyle(.white).rotationEffect(.degrees(90))
                .at(mix(140, 208, plug), 128)
        }
    }

    private var meeting: some View {
        let open = bump(t, 0.14, 0.28, 0.86, 0.95)
        return ZStack {
            notchShell(open, height: 82) {
                HStack(spacing: 10) {
                    Capsule().fill(.purple).frame(width: 4, height: 30)
                    VStack(alignment: .leading, spacing: 6) {
                        Capsule().fill(.white.opacity(0.9)).frame(width: 120, height: 6)
                        Capsule().fill(.orange).frame(width: 64, height: 5)
                    }
                    Spacer()
                    Image(systemName: "video.fill").font(.system(size: 13)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 26)
                        .background(Capsule().fill(.green)).scaleEffect(1 + 0.08 * abs(sin(CGFloat(t) * .pi * 6)))
                }
                .padding(.horizontal, 26).padding(.top, 20)
            }
            MiniCursor(pressed: bump(t, 0.6, 0.63, 0.65, 0.7)).position(mix(CGPoint(x: 460, y: 160), CGPoint(x: 408, y: 62), ramp(t, 0.36, 0.56)))
        }
    }

    // The rest

    private var clipboard: some View {
        let show = bump(t, 0.16, 0.24, 0.66, 0.72), step = ramp(t, 0.34, 0.4) + ramp(t, 0.48, 0.54), pasted = bump(t, 0.7, 0.76, 0.94, 0.99)
        return ZStack {
            MiniPanel().place(CGRect(x: 40, y: 24, width: 220, height: 128))
            VStack(alignment: .leading, spacing: 9) {
                ForEach([150, 170, 120], id: \.self) { Capsule().fill(.white.opacity(0.35)).frame(width: $0, height: 5) }
                RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [.orange, .pink], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 84, height: 46).scaleEffect(0.6 + 0.4 * pasted, anchor: .topLeading).opacity(Double(pasted))
            }
            .frame(width: 180, alignment: .leading).at(150, 92)
            ZStack(alignment: .top) {
                MiniPanel()
                RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.22)).frame(width: 184, height: 32).offset(y: 12 + step * 36)
                VStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { i in
                        HStack(spacing: 9) {
                            Group {
                                if i == 2 { RoundedRectangle(cornerRadius: 4).fill(LinearGradient(colors: [.orange, .pink], startPoint: .leading, endPoint: .trailing)) }
                                else { Image(systemName: ["text.alignleft", "link"][i]).font(.system(size: 12)).foregroundStyle(.white) }
                            }
                            .frame(width: 30, height: 20)
                            Capsule().fill(.white.opacity(0.7)).frame(width: [104, 84, 60][i], height: 5)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12).frame(height: 32)
                    }
                }
                .padding(.top, 12)
            }
            .place(CGRect(x: 304, y: 24, width: 204, height: 128)).scaleEffect(0.9 + 0.1 * show).opacity(Double(show))
            MiniKeys(keys: ["⇧", "⌘", "V"], pressed: bump(t, 0.1, 0.13, 0.16, 0.2)).at(280, 170)
        }
    }

    private var screenshot: some View {
        let freeze = bump(t, 0.1, 0.14, 0.92, 0.98), select = ramp(t, 0.2, 0.38), draw = ramp(t, 0.46, 0.58), arrow = ramp(t, 0.62, 0.7)
        let area = CGRect(x: 150, y: 24, width: 264 * select, height: 118 * select)
        // The ball keeps bouncing until the screen freezes.
        let clock = t < 0.12 ? t : t > 0.95 ? t : 0.12
        return ZStack {
            MiniWindow(tint: .indigo).place(CGRect(x: 170, y: 36, width: 220, height: 104))
            Circle().fill(.orange.gradient).frame(width: 26, height: 26).at(326, 104 - 30 * abs(sin(CGFloat(clock) * .pi * 14)))
            Path { p in p.addRect(CGRect(x: -120, y: 0, width: 800, height: 188)); if select > 0 { p.addRect(area) } }
                .fill(.black.opacity(0.42 * Double(freeze)), style: FillStyle(eoFill: true))
            Rectangle().strokeBorder(.white, lineWidth: 1.5).place(area).opacity(select > 0 && freeze > 0.1 ? 1 : 0)
            Ellipse().trim(from: 0, to: draw).stroke(.red, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .place(CGRect(x: 300, y: 76, width: 54, height: 48)).opacity(Double(freeze))
            Path { p in
                p.move(to: CGPoint(x: 222, y: 122)); p.addLine(to: CGPoint(x: 290, y: 106))
                p.move(to: CGPoint(x: 278, y: 100)); p.addLine(to: CGPoint(x: 290, y: 106)); p.addLine(to: CGPoint(x: 281, y: 116))
            }
            .trim(from: 0, to: arrow).stroke(.yellow, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round)).opacity(Double(freeze))
            HStack(spacing: 11) {
                ForEach(["pencil.tip", "arrow.up.right", "rectangle", "drop.halffull", "doc.on.doc"], id: \.self) { Image(systemName: $0) }
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 14).frame(height: 26)
            .background(Capsule().fill(.black.opacity(0.75))).opacity(Double(ramp(t, 0.38, 0.44) - ramp(t, 0.9, 0.96))).at(282, 164)
            MiniCursor(pressed: bump(t, 0.18, 0.2, 0.37, 0.4))
                .position(t < 0.42 ? CGPoint(x: 156 + 264 * select, y: 32 + 118 * select) : mix(CGPoint(x: 420, y: 150), CGPoint(x: 358, y: 108), ramp(t, 0.42, 0.48)))
            MiniKeys(keys: ["⌃", "⌥", "S"], pressed: bump(t, 0.06, 0.09, 0.12, 0.16)).at(72, 160)
        }
    }

    private var sound: some View {
        let swap = bump(t, 0.4, 0.5, 0.88, 0.97)
        return ZStack {
            HStack(spacing: 4) {
                ForEach(0..<30, id: \.self) { i in
                    let phase = CGFloat(t) * .pi * 8 + CGFloat(i) * 0.55
                    Capsule().fill(.white.opacity(0.85)).frame(width: 4, height: 8 + 34 * abs(sin(phase) * cos(phase * 0.37)))
                }
            }
            .at(280, 50)
            ForEach(0..<2, id: \.self) { i in
                let on = i == 0 ? 1 - swap : swap
                HStack(spacing: 10) {
                    Image(systemName: i == 0 ? "laptopcomputer" : "headphones").font(.system(size: 20))
                    VStack(alignment: .leading, spacing: 6) {
                        Capsule().frame(width: 70, height: 5)
                        Capsule().fill(.white.opacity(0.25)).frame(width: 92, height: 5)
                            .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: mix(20, 72, on), height: 5) }
                    }
                    Image(systemName: "checkmark.circle.fill").opacity(Double(on))
                }
                .foregroundStyle(.white).frame(width: 200, height: 58).background(MiniPanel())
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(Double(0.9 * on)), lineWidth: 1.5))
                .scaleEffect(1 + 0.04 * on).at(170 + CGFloat(i) * 220, 128)
            }
        }
    }

    private var brightness: some View {
        let night = bump(t, 0.3, 0.5, 0.8, 0.98)
        return ZStack {
            Image(systemName: "display").font(.system(size: 132, weight: .thin)).foregroundStyle(.white).at(210, 92)
            RoundedRectangle(cornerRadius: 5).fill(LinearGradient(colors: [.orange, .pink, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: 5).fill(.black.opacity(0.68 * night))).place(CGRect(x: 137, y: 42, width: 146, height: 78))
            Image(systemName: "sun.max.fill").font(.system(size: 34)).foregroundStyle(.yellow).opacity(Double(1 - night)).at(400, 70 + 30 * night)
            Image(systemName: "moon.stars.fill").font(.system(size: 34)).foregroundStyle(.white).opacity(Double(night)).at(400, 100 - 30 * night)
            Capsule().fill(.white.opacity(0.3)).frame(width: 130, height: 8)
                .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: mix(116, 36, night), height: 8) }.at(400, 132)
        }
    }

    private var awake: some View {
        let on = bump(t, 0.22, 0.34, 0.86, 0.96)
        return ZStack {
            Image(systemName: "laptopcomputer").font(.system(size: 116, weight: .thin)).foregroundStyle(.white).at(210, 96)
            RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.12 + 0.7 * Double(on))).place(CGRect(x: 154, y: 53, width: 112, height: 68))
            Image(systemName: on > 0.5 ? "sun.max.fill" : "moon.zzz.fill").font(.system(size: 26)).foregroundStyle(on > 0.5 ? .orange : .white).at(210, 87)
            Image(systemName: "cup.and.saucer.fill").font(.system(size: 52)).foregroundStyle(.white).at(390, 104)
            ForEach(0..<3, id: \.self) { i in
                let rise = CGFloat((t * 2 + Double(i) / 3).truncatingRemainder(dividingBy: 1))
                Capsule().fill(.white.opacity(Double((1 - rise) * on))).frame(width: 4, height: 16).at(372 + CGFloat(i) * 14, 68 - rise * 30)
            }
        }
    }
}

// MARK: - Overview

/// General's stage: the Mac and Augment right now.
struct OverviewStage: View {
    @EnvironmentObject private var preferences: SharedPreferences
    @ObservedObject private var stats = SystemStatsService.shared
    @ObservedObject private var status = PermissionStatus.shared

    var body: some View {
        let s = stats.snapshot
        ZStack {
            DemoWallpaper(tint: .indigo)
            HStack(spacing: 22) {
                VStack(spacing: 8) {
                    if let icon = AugmentApplicationIcon.load() ?? NSApp.applicationIconImage {
                        Image(nsImage: icon).resizable().frame(width: 76, height: 76).shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                    }
                    Label(status.missing.isEmpty ? Localizer.string("set.ov.ready")
                            : String(format: Localizer.string("set.ov.perms"), status.missing.count),
                          systemImage: status.missing.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .fixedSize()
                }
                .frame(width: 128)
                gauge(title: Localizer.string("stats.cpu"), fraction: s.cpu, value: "\(Int((s.cpu * 100).rounded()))%",
                      own: SystemStatsModule.ownCPU(s.own))
                gauge(title: Localizer.string("stats.memory"),
                      fraction: s.memoryTotal > 0 ? Double(s.memoryUsed) / Double(s.memoryTotal) : 0,
                      value: "\(SystemStatsModule.gb(s.memoryUsed)) GB", own: SystemStatsModule.ownMemory(s.own))
                VStack(spacing: 2) {
                    Text("\(preferences.activeFeatureCount)").font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(Localizer.string("set.ov.active")).font(.system(size: 11, weight: .medium)).opacity(0.8)
                }
                .frame(width: 96)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .frame(height: DemoStage.height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: Color.indigo.opacity(0.22), radius: 14, y: 6)
        .onAppear { stats.retain() }
        .onDisappear { stats.release() }
    }

    private func gauge(title: String, fraction: Double, value: String, own: String) -> some View {
        VStack(spacing: 7) {
            ZStack {
                Circle().stroke(.white.opacity(0.2), lineWidth: 9)
                Circle().trim(from: 0, to: min(max(fraction, 0.005), 1))
                    .stroke(LinearGradient(colors: [.cyan, .white], startPoint: .top, endPoint: .bottom), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.8), value: fraction)
                VStack(spacing: 0) {
                    Text(value).font(.system(size: 16, weight: .bold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
                    Text(title).font(.system(size: 10, weight: .medium)).opacity(0.75)
                }
                .padding(.horizontal, 12)
            }
            .frame(width: 98, height: 98)
            Text("Augment \(own)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(Capsule().fill(.black.opacity(0.25)))
                .fixedSize()
        }
        .help(Localizer.string("stats.own"))
    }
}

extension SharedPreferences {
    /// The main switches that are on, for the overview.
    var activeFeatureCount: Int {
        [windowPreviewsEnabled, dockClickBehaviorEnabled, dockScrollEnabled, dockLockEnabled, windowSwitcherEnabled,
         windowSnappingEnabled, snapLayoutsEnabled, showDesktopEnabled, windowArrangementsEnabled, mouseScrollReversed, trackpadMiddleClick, trackpadTitleSwipe, quitGuardEnabled, lastWindowQuitEnabled, frozenAppsEnabled, breakReminderEnabled, colorPickerEnabled, deviceBatteriesEnabled, fileCutPasteEnabled, finderPasteImageEnabled,
         finderEnterBehavior != .system, finderF2Enabled, finderBackspaceEnabled, finderBlankDoubleClickEnabled,
         finderMiddleClickEnabled, finderNewFileMenuEnabled, finderExtraMenuEnabled, folderQuickLookEnabled, notchEnabled,
         meetingsEnabled, clipboardPanelEnabled || clipboardHistoryEnabled, screenshotToolEnabled, screenshotShelfEnabled,
         volumeMixerEnabled, pauseOnHeadphonesRemoved, displayKeysEnabled, brightnessScheduleEnabled].filter { $0 }.count
    }
}
