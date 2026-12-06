import Foundation

final class AutoRaisePolicy {
    static let finderBundleID = "com.apple.finder"

    var isEnabled: Bool
    private var suppressedUntil: Date = .distantPast
    private var knownWindowIDs = Set<Int32>()
    private var initializedWindows = false

    init(isEnabled: Bool = true) {
        self.isEnabled = isEnabled
    }

    func suppress(for seconds: TimeInterval, now: Date = Date()) {
        let target = now.addingTimeInterval(seconds)
        if target > suppressedUntil { suppressedUntil = target }
    }

    func isSuppressed(at now: Date = Date()) -> Bool {
        now < suppressedUntil
    }

    func shouldRaiseOnAppActivation(bundleID: String?, now: Date = Date()) -> Bool {
        guard isEnabled, bundleID == Self.finderBundleID else { return false }
        return !isSuppressed(at: now)
    }

    func detectNewWindow(currentWindowIDs: [Int32]) -> Bool {
        let currentSet = Set(currentWindowIDs)
        if !initializedWindows {
            knownWindowIDs = currentSet
            initializedWindows = true
            return false
        }
        let hasNew = !currentSet.subtracting(knownWindowIDs).isEmpty
        knownWindowIDs = currentSet
        return hasNew
    }
}
