import CoreGraphics
import Foundation
import Synchronization

/// Event tap that reverses scroll-wheel events and leaves trackpad and Magic Mouse events alone.
///
/// The tap runs on its own thread, so a busy main thread cannot make the system disable it by timeout.
/// While inactive the tap is disabled and events bypass the process.
///
/// `port` is written once on the main actor, before the tap thread starts, and only read afterwards.
final class ScrollTap: @unchecked Sendable {
    private let active = Atomic(false)
    private var port: CFMachPort?

    /// Creates the tap. Fails until the app has Accessibility access.
    @MainActor func start() -> Bool {
        if port != nil { return true }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: 1 << CGEventType.scrollWheel.rawValue,
            callback: scrollTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        CGEvent.tapEnable(tap: tap, enable: active.load(ordering: .relaxed))
        port = tap

        nonisolated(unsafe) let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CFRunLoopRun()
        }
        thread.name = "Turvy scroll tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    @MainActor func setActive(_ value: Bool) {
        active.store(value, ordering: .relaxed)
        if let tap = port {
            CGEvent.tapEnable(tap: tap, enable: value)
        }
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if active.load(ordering: .relaxed), let tap = port {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        case .scrollWheel where event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0:
            ScrollTap.reverse(event)
        default:
            break
        }
    }

    /// Negates every delta field on both axes. Axis 1 is vertical, axis 2 horizontal.
    ///
    /// Writing the line delta makes CoreGraphics recompute the point and fixed-point deltas,
    /// so all three values are read first and the line delta is written first.
    static func reverse(_ event: CGEvent) {
        for (line, fixed, point) in [
            (CGEventField.scrollWheelEventDeltaAxis1, CGEventField.scrollWheelEventFixedPtDeltaAxis1, CGEventField.scrollWheelEventPointDeltaAxis1),
            (.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventPointDeltaAxis2),
        ] {
            let lineValue = event.getIntegerValueField(line)
            let fixedValue = event.getDoubleValueField(fixed)
            let pointValue = event.getIntegerValueField(point)
            event.setIntegerValueField(line, value: -lineValue)
            event.setDoubleValueField(fixed, value: -fixedValue)
            event.setIntegerValueField(point, value: -pointValue)
        }
    }
}

private func scrollTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, info: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let info {
        Unmanaged<ScrollTap>.fromOpaque(info).takeUnretainedValue().handle(type, event)
    }
    return Unmanaged.passUnretained(event)
}
