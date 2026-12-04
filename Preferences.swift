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

    private func read(_ key: String) -> Bool {
        defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }

    func setEnabled(_ value: Bool) { write(value, key: "WowSpanEnabled") }
    func setShowsMenuBar(_ value: Bool) { write(value, key: "WowSpanShowsMenuBar") }

    private func write(_ value: Bool, key: String) {
        defaults.set(value, forKey: key)
        // Flush the shared suite before waking the other GUI process.
        defaults.synchronize()
        if domain == Self.domain {
            DistributedNotificationCenter.default().postNotificationName(Self.changed, object: nil,
                                                                          userInfo: nil, deliverImmediately: true)
        }
    }
}
