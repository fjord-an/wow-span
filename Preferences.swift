import Foundation

struct SpanPreferences {
    static let domain = "com.scottlandes.wow-span"
    static let changed = Notification.Name(domain + ".preferences-changed")
    static let openPermissions = Notification.Name(domain + ".open-permissions")

    private let domain: String
    let defaults: UserDefaults
    init(domain: String = Self.domain) {
        self.domain = domain
        defaults = Bundle.main.bundleIdentifier == domain ? .standard : UserDefaults(suiteName: domain)!
    }

    var enabled: Bool { read("WowSpanEnabled") }
    var showsMenuBar: Bool { read("WowSpanShowsMenuBar") }
    var displaySelection: DisplaySelection? {
        defaults.stringArray(forKey: "WowSpanDisplaySelection").flatMap(DisplaySelection.init(stored:))
    }

    private func read(_ key: String) -> Bool {
        defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }

    func setEnabled(_ value: Bool) { write(value, key: "WowSpanEnabled") }
    func setShowsMenuBar(_ value: Bool) { write(value, key: "WowSpanShowsMenuBar") }
    func setDisplaySelection(_ value: DisplaySelection?) { write(value?.stored, key: "WowSpanDisplaySelection") }

    private func write(_ value: Any?, key: String) {
        defaults.set(value, forKey: key)
        // Flush the shared suite before waking the other GUI process.
        defaults.synchronize()
        if domain == Self.domain {
            DistributedNotificationCenter.default().postNotificationName(Self.changed, object: nil,
                                                                          userInfo: nil, deliverImmediately: true)
        }
    }
}
