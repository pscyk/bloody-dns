import Foundation
import SystemConfiguration

/// Blood requests a fresh snapshot on startup and when network settings change.
enum Monitor {
    static func current() -> (String, [String], Bool) {
        let store = SCDynamicStoreCreate(nil, "Bloody DNS" as CFString, nil, nil)
        func get(_ key: String) -> [String: Any] {
            SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any] ?? [:]
        }
        let dns = get("State:/Network/Global/DNS")
        let ips = dns["ServerAddresses"] as? [String] ?? []
        let route = get("State:/Network/Global/IPv4")["PrimaryService"] as? String
            ?? get("State:/Network/Global/IPv6")["PrimaryService"] as? String
        let scoped = dns["__IF_INDEX__"] != nil || dns["__CONFIGURATION_ID__"] != nil
        return (route ?? "", ips, scoped)
    }
}
