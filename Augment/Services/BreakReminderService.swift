import AppKit
import CoreAudio

/// Suggests a break after a while at the Mac, but not during a call.
@MainActor
final class BreakReminderService {
    static let shared = BreakReminderService()
    static let choices = [30.0, 45, 60, 90]

    private var timer: Timer?
    private var clock = BreakClock()
    private var last = Date()
    private var minutes = 60.0
    private let notice = NoticePanel(row: 2)

    func start(minutes: Double) {
        self.minutes = max(minutes, 5)
        guard timer == nil else { return }
        clock.restart()
        last = Date()
        let timer = Timer(timeInterval: 30, repeats: true) { _ in MainActor.assumeIsolated { BreakReminderService.shared.tick() } }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        notice.close()
    }

    private func tick() {
        let now = Date()
        defer { last = now }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard !notice.isVisible else {
            if idle >= BreakClock.away { notice.close(); clock.restart() }
            return
        }
        if clock.add(now.timeIntervalSince(last), idle: idle, isBusy: Self.isMicrophoneInUse(), every: minutes * 60) { remind() }
    }

    func remind() {
        clock.restart()
        notice.show(icon: NoticeView.symbol("figure.walk", .systemGreen), title: Localizer.string("break.title"),
                    text: String(format: Localizer.string("break.text"), Int(minutes)), actions: [
                        .init(title: Localizer.string("break.later")) { [weak self] in
                            guard let self else { return }
                            self.clock.snooze(600, every: self.minutes * 60)
                        },
                        .init(title: Localizer.string("break.ok")) {}
                    ])
    }

    /// On a call, or recording. Only asks macOS whether the device is on.
    static func isMicrophoneInUse() -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr, device != 0 else { return false }
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        // The microphone's own side; headphones also play sound.
        address.mScope = kAudioObjectPropertyScopeInput
        var isRunning = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &isRunning) == noErr && isRunning != 0
    }
}
