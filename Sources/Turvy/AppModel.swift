import AppKit
import ApplicationServices
import Observation
import ServiceManagement

@MainActor @Observable
final class AppModel {
    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Key.enabled); apply() }
    }

    var wheel: ScrollDirection {
        didSet { defaults.set(wheel.rawValue, forKey: Key.wheel); apply() }
    }

    /// The system Natural scrolling checkbox. It drives the trackpad, and the wheel when Turvy does not reverse it.
    private(set) var system: ScrollDirection

    private(set) var isTrusted = AXIsProcessTrusted()

    private(set) var launchesAtLogin = SMAppService.mainApp.status == .enabled

    private let defaults = UserDefaults.standard
    private let tap = ScrollTap()

    init() {
        let system = Self.readSystemDirection()
        self.system = system
        isEnabled = defaults.object(forKey: Key.enabled) as? Bool ?? true
        wheel = defaults.string(forKey: Key.wheel).flatMap(ScrollDirection.init) ?? system.opposite

        DistributedNotificationCenter.default().addObserver(
            forName: .init("SwipeScrollDirectionDidChangeNotification"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemDirectionChanged() }
        }

        if isTrusted {
            startTap()
        } else {
            Task { await waitForTrust() }
        }
    }

    /// Turvy reverses the wheel only when the user's choice differs from the system checkbox.
    var reversesWheel: Bool { isEnabled && wheel != system }

    func requestAccess() {
        // The value of kAXTrustedCheckOptionPrompt, which Swift 6 rejects as a mutable global.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    func setLaunchesAtLogin(_ value: Bool) {
        do {
            if value {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }

    func refreshLaunchAtLogin() {
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }

    func openTrackpadSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension")!)
    }

    private func systemDirectionChanged() {
        system = Self.readSystemDirection()
        apply()
    }

    /// macOS posts no notification when Accessibility is granted, so poll until it is. Runs only before access exists.
    private func waitForTrust() async {
        while !AXIsProcessTrusted() {
            try? await Task.sleep(for: .seconds(1))
        }
        isTrusted = true
        startTap()
        // An app that never registered reports .notFound, not .notRegistered.
        if [.notRegistered, .notFound].contains(SMAppService.mainApp.status) {
            setLaunchesAtLogin(true)
        }
    }

    private func startTap() {
        if !tap.start() {
            NSLog("Turvy: CGEvent.tapCreate failed although Accessibility is granted")
        }
        apply()
    }

    private func apply() {
        tap.setActive(reversesWheel)
    }

    private static func readSystemDirection() -> ScrollDirection {
        let key = "com.apple.swipescrolldirection" as CFString
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        let natural = CFPreferencesCopyAppValue(key, kCFPreferencesAnyApplication) as? Bool ?? true
        return natural ? .natural : .classic
    }

    private enum Key {
        static let enabled = "enabled"
        static let wheel = "wheelDirection"
    }
}
