import AppKit
import CoreGraphics
import Foundation

public final class AutoLockMonitor {
    private var idleTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    private let onTrigger: @Sendable (String) -> Void
    private var settingsProvider: () -> VeilSettings

    public init(
        settingsProvider: @escaping () -> VeilSettings,
        onTrigger: @escaping @Sendable (String) -> Void
    ) {
        self.settingsProvider = settingsProvider
        self.onTrigger = onTrigger
    }

    public func start() {
        stop()

        let wsCenter = NSWorkspace.shared.notificationCenter
        let sleepObs = wsCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.settingsProvider().lockOnSleep else { return }
            self.onTrigger("Mac going to sleep")
        }

        let resignObs = wsCenter.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.settingsProvider().lockOnScreenLock else { return }
            self.onTrigger("User session resigned")
        }
        observers = [sleepObs, resignObs]

        let distCenter = DistributedNotificationCenter.default()
        let screenLockObs = distCenter.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.settingsProvider().lockOnScreenLock else { return }
            self.onTrigger("Screen locked")
        }
        distributedObservers = [screenLockObs]

        idleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.checkIdleTimeout()
        }
    }

    public func stop() {
        idleTimer?.invalidate()
        idleTimer = nil

        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in observers {
            wsCenter.removeObserver(obs)
        }
        observers.removeAll()

        let distCenter = DistributedNotificationCenter.default()
        for obs in distributedObservers {
            distCenter.removeObserver(obs)
        }
        distributedObservers.removeAll()
    }

    private func checkIdleTimeout() {
        let minutes = settingsProvider().autoLockIdleMinutes
        guard minutes > 0 else { return }

        let idleSeconds = CGEventSource.secondsSinceLastEventType(
            .combinedSessionState,
            eventType: CGEventType(rawValue: ~0)!
        )
        if idleSeconds >= Double(minutes * 60) {
            onTrigger("Idle timeout (\(minutes) min)")
        }
    }

    deinit {
        stop()
    }
}
