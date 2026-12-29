import Foundation
import Security
import SystemConfiguration

struct ServiceInfo: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let servers: [String]
    let managed: Bool
    let backedUp: Bool
}

enum PlainDNS {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    struct Backup: Codable, Equatable {
        let original: [String]?
        let applied: [String]
    }

    // Before committing the system settings, persist both sides of the change.
    // If the process exits mid-commit, the saved DNS list identifies which won.
    struct Journal: Codable {
        var saved: [String: Backup] = [:]
        var pending: [String: Backup] = [:]

        struct Record: Encodable {
            let current, target: [String]?
            let saved, pending: Backup?
        }

        struct Transition: Decodable {
            let next: [String]?
            let saved, pending: Backup?
            let managed: Bool
        }

        func transition(_ id: String, current: [String]?, target: [String]? = nil) throws -> Transition {
            let state = Record(current: current, target: target, saved: saved[id], pending: pending[id])
            return try Engine.run(state, roam_change)
        }

        mutating func plan(_ id: String, current: [String]?, target: [String]?) throws -> [String]? {
            let change = try transition(id, current: current, target: target)
            saved[id] = change.saved
            pending[id] = change.pending
            return change.next
        }

        mutating func finish(_ ids: [String]) {
            for id in ids {
                saved[id] = pending.removeValue(forKey: id)
            }
        }

        static var url: URL {
            URL.applicationSupportDirectory.appending(path: "Bloody DNS/plain-dns.json")
        }

        // Read legacy state until the first write to the new location. An empty
        // journal after restore is authoritative and prevents importing it again.
        static func load() throws -> Journal {
            try load(from: url, fallback: URL.applicationSupportDirectory.appending(path: "RoamDNS/plain-dns.json"))
        }

        static func load(from url: URL, fallback: URL? = nil) throws -> Journal {
            do {
                let journal = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: url))
                try journal.validate()
                return journal
            } catch CocoaError.fileReadNoSuchFile {
                if let fallback { return try load(from: fallback) }
                return Journal()
            } catch {
                throw Failure("Could not read the previous DNS settings at \(url.path). \(error.localizedDescription)")
            }
        }

        // Validate before writing as well as after decoding. An unusual OS
        // value must never leave us with an unreadable backup after commit.
        private func validate() throws {
            for entries in [saved, pending] {
                for entry in entries.values {
                    guard (1...8).contains(entry.applied.count), entry.applied.allSatisfy(PlainDNS.valid),
                          (entry.original ?? []).allSatisfy(PlainDNS.validOriginal) else {
                        throw Failure("Cannot safely preserve these DNS server addresses.")
                    }
                }
            }
        }

        func save(to url: URL = url) throws {
            try validate()
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(self).write(to: url, options: .atomic)
        }
    }

    private static let key = kSCPropNetDNSServerAddresses as String

    private struct Service {
        let id: String
        let name: String
        let dns: SCNetworkProtocol
        let config: [String: Any]
        var current: [String]? { config[key] as? [String] }
    }

    static func systemError(_ message: String, code: Int32 = SCError()) -> Failure {
        switch Int(code) {
        case Int(errAuthorizationCanceled):
            return Failure("\(message) Authorization was canceled.")
        case Int(errAuthorizationDenied), kSCStatusAccessError:
            return Failure("\(message) macOS did not grant permission. Check administrator access.")
        case kSCStatusPrefsBusy, kSCStatusLocked, kSCStatusStale:
            return Failure("\(message) Network settings are in use. Refresh and try again.")
        default:
            return Failure("\(message) \(String(cString: SCErrorString(code)))")
        }
    }

    private static func services(_ prefs: SCPreferences) throws -> [Service] {
        guard let locations = SCNetworkSetCopyAll(prefs) as? [SCNetworkSet] else {
            throw systemError("Could not read network locations.")
        }
        let allowed = [kSCNetworkInterfaceTypeIEEE80211 as String,
                       kSCNetworkInterfaceTypeEthernet as String, "Bridge",
                       kSCNetworkInterfaceTypeBond as String, kSCNetworkInterfaceTypeVLAN as String]
        var result: [Service] = []
        var seen = Set<String>()
        for location in locations {
            guard let list = SCNetworkSetCopyServices(location) as? [SCNetworkService] else {
                throw systemError("Could not read network services.")
            }
            for service in list {
                guard let iface = SCNetworkServiceGetInterface(service),
                      let kind = SCNetworkInterfaceGetInterfaceType(iface) as String?,
                      allowed.contains(kind),
                      let id = SCNetworkServiceGetServiceID(service) as String?,
                      seen.insert(id).inserted else { continue }
                // Skip internal adapters hidden by System Settings.
                let path = "/NetworkServices/\(id)/Interface" as CFString
                let hardware = SCPreferencesPathGetValue(prefs, path) as? [String: Any]
                guard hardware?["HiddenConfiguration"] as? Bool != true,
                      let dns = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeDNS),
                      SCNetworkProtocolGetEnabled(dns) else { continue }
                var name = SCNetworkServiceGetName(service) as String? ?? kind
                if locations.count > 1, let label = SCNetworkSetGetName(location) as String? {
                    name += " (\(label))"
                }
                let config = SCNetworkProtocolGetConfiguration(dns) as? [String: Any] ?? [:]
                if let value = config[key], !(value is [String]) {
                    throw Failure("Cannot safely back up DNS for \(name).")
                }
                result.append(Service(id: id, name: name, dns: dns, config: config))
            }
        }
        return result.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    static func snapshot() throws -> [ServiceInfo] {
        guard let prefs = SCPreferencesCreate(nil, "Bloody DNS" as CFString, nil) else {
            throw systemError("Could not open network settings.")
        }
        return try snapshot(prefs, journal: Journal.load())
    }

    static func snapshot(_ prefs: SCPreferences, journal: Journal) throws -> [ServiceInfo] {
        try describe(services(prefs), journal: journal)
    }

    private static func describe(_ list: [Service], journal: Journal) throws -> [ServiceInfo] {
        try list.map { service in
            let entry = try journal.transition(service.id, current: service.current)
            return ServiceInfo(id: service.id, name: service.name, servers: service.current ?? [],
                               managed: entry.managed,
                               backedUp: entry.saved != nil)
        }
    }

    static func valid(_ value: String) -> Bool {
        guard !value.utf8.contains(0), !value.contains("%") else { return false }
        var v4 = in_addr()
        var v6 = in6_addr()
        return inet_pton(AF_INET, value, &v4) == 1 || inet_pton(AF_INET6, value, &v6) == 1
    }

    // A pre-existing IPv6 resolver may be scoped to a disconnected adapter.
    // Preserve its zone verbatim even if that interface is currently absent.
    private static func validOriginal(_ value: String) -> Bool {
        if valid(value) { return true }
        let parts = value.split(separator: "%", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[0].contains(":") && valid(String(parts[0]))
            && !parts[1].isEmpty && parts[1].allSatisfy {
                $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0))
            }
    }

    static func apply(_ servers: [String], reviewed: [ServiceInfo]) throws {
        guard (1...8).contains(servers.count), servers.allSatisfy(valid) else {
            throw Failure("Enter one to eight valid IPv4 or IPv6 addresses.")
        }
        try update(servers, reviewed: reviewed)
    }

    static func restore(reviewed: [ServiceInfo]) throws { try update(nil, reviewed: reviewed) }

    // Called before requesting rights. Restoring only external edits or
    // connections that already had the selected DNS needs no OS writes.
    static func requiresWrite(_ target: [String]?, current: [ServiceInfo], reviewed: [ServiceInfo],
                              journal: Journal) throws -> Bool {
        guard current == reviewed, !current.isEmpty else { throw changedSinceReview }
        if let target {
            for item in current where !item.managed && !item.servers.allSatisfy(validOriginal) {
                throw Failure("Cannot safely back up DNS for \(item.name).")
            }
            return current.contains { $0.servers != target }
        }
        for item in current where item.managed {
            let record = try journal.transition(item.id, current: item.servers)
            if record.next != item.servers { return true }
        }
        return false
    }

    private static func update(_ target: [String]?, reviewed: [ServiceInfo]) throws {
        guard let before = SCPreferencesCreate(nil, "Bloody DNS" as CFString, nil) else {
            throw systemError("Could not open network settings.")
        }
        var initial = try Journal.load()
        let current = try snapshot(before, journal: initial)
        if try !requiresWrite(target, current: current, reviewed: reviewed, journal: initial) {
            if target == nil && current.contains(where: { $0.backedUp }) {
                for item in current where item.backedUp {
                    initial.saved[item.id] = nil
                    initial.pending[item.id] = nil
                }
                try initial.save()
            }
            return
        }
        var authorization: AuthorizationRef?
        let status = AuthorizationCreate(nil, nil, [.interactionAllowed, .extendRights], &authorization)
        guard status == errAuthorizationSuccess, let authorization else {
            throw systemError("Could not request access to network settings.", code: status)
        }
        defer { AuthorizationFree(authorization, []) }
        guard let prefs = SCPreferencesCreateWithAuthorization(nil, "Bloody DNS" as CFString, nil, authorization),
              SCPreferencesLock(prefs, false) else {
            throw systemError("Could not obtain access to network settings.")
        }
        defer { SCPreferencesUnlock(prefs) }

        var journal = try Journal.load()
        let (ids, changed) = try stage(target, prefs: prefs, journal: &journal, reviewed: reviewed)
        if changed {
            try journal.save()
            guard SCPreferencesCommitChanges(prefs) else {
                throw systemError("Could not save DNS settings.")
            }
        }
        journal.finish(ids)
        guard !changed || SCPreferencesApplyChanges(prefs) else {
            throw systemError("DNS was saved but could not be activated. Reconnect to your network.")
        }
        do {
            try journal.save()
        } catch {
            throw Failure("DNS was applied, but the backup could not be finalized. \(error.localizedDescription)")
        }
    }

    static let changedSinceReview = Failure("Connections changed. Refresh and review them before confirming again.")

    // Compare against the exact services to be modified, while holding the
    // preferences lock. Authorization may have taken time since confirmation.
    static func stage(_ target: [String]?, prefs: SCPreferences, journal: inout Journal,
                      reviewed: [ServiceInfo]) throws -> ([String], Bool) {
        let list = try services(prefs)
        guard try describe(list, journal: journal) == reviewed else { throw changedSinceReview }
        guard !list.isEmpty else { throw Failure("No eligible network services were found.") }
        var changed = false
        for service in list {
            let next = try journal.plan(service.id, current: service.current, target: target)
            guard next != service.current else { continue }
            var config = service.config
            config[key] = next
            guard SCNetworkProtocolSetConfiguration(service.dns, config as CFDictionary) else {
                throw systemError("Could not prepare DNS for \(service.name).")
            }
            changed = true
        }
        return (list.map(\.id), changed)
    }
}
