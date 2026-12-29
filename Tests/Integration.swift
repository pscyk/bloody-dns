import Foundation
import SystemConfiguration

// Exercise the real SystemConfiguration write path with no access to the system store.
@main
struct Integration {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "preferences.plist")
        let backup = dir.appending(path: "journal.json")
        let names = ["Wi-Fi", "Ethernet", "Tunnel", "Empty DNS", "Internal", "Disabled DNS"]
        var services: [String: Any] = [:]
        var links: [String: Any] = [:]
        for (i, name) in names.enumerated() {
            let type = name == "Tunnel" ? "VPN" : "Ethernet"
            let id = UUID().uuidString
            var dns: [String: Any] = ["SearchDomains": ["test.example"]]
            if i != 0 { dns["ServerAddresses"] = ["192.0.2.1"] }
            if name == "Empty DNS" { dns = [:] }
            if name == "Disabled DNS" { dns["__INACTIVE__"] = 1 }
            var iface: [String: Any] = ["Type": type, "DeviceName": "en\(i)", "Hardware": i == 0 ? "AirPort" : type]
            if name == "Internal" { iface["HiddenConfiguration"] = true }
            services[id] = [
                "UserDefinedName": name,
                "Interface": iface,
                "DNS": dns, "IPv4": ["ConfigMethod": "DHCP"]
            ] as [String: Any]
            links[id] = ["__LINK__": "/NetworkServices/\(id)"]
        }
        let root: [String: Any] = [
            "CurrentSet": "/Sets/Test",
            "Sets": ["Test": ["UserDefinedName": "Test", "Network": ["Service": links]] as [String: Any]],
            "NetworkServices": services
        ]
        try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0).write(to: file)

        func run(_ target: [String]?) throws -> [String: [String]] {
            let prefs = SCPreferencesCreate(nil, "Isolated Bloody DNS test" as CFString, file.path as CFString)!
            var journal = try PlainDNS.Journal.load(from: backup)
            // macOS requires authorization to commit even a scratch preferences file.
            // Serialize the staged tree ourselves, never activate it.
            let reviewed = try PlainDNS.snapshot(prefs, journal: journal)
            precondition(Set(reviewed.map(\.name)) == ["Wi-Fi", "Ethernet", "Empty DNS"])
            let old = reviewed[0]
            func modified(id: String? = nil, name: String? = nil, servers: [String]? = nil,
                          managed: Bool? = nil, backedUp: Bool? = nil) -> [ServiceInfo] {
                var rows = reviewed
                rows[0] = ServiceInfo(id: id ?? old.id, name: name ?? old.name, servers: servers ?? old.servers,
                                      managed: managed ?? old.managed, backedUp: backedUp ?? old.backedUp)
                return rows
            }
            for stale in [[], Array(reviewed.dropFirst()), modified(id: UUID().uuidString),
                          modified(name: "New name"), modified(servers: ["192.0.2.55"]),
                          modified(managed: !old.managed), modified(backedUp: !old.backedUp)] {
                do {
                    _ = try PlainDNS.stage(target, prefs: prefs, journal: &journal, reviewed: stale)
                    fatalError("Stale service confirmation was accepted")
                } catch let error as PlainDNS.Failure {
                    precondition(error.errorDescription == PlainDNS.changedSinceReview.errorDescription)
                }
                let unchanged = try PlainDNS.snapshot(prefs, journal: journal)
                precondition(unchanged == reviewed)
            }
            let (ids, changed) = try PlainDNS.stage(target, prefs: prefs, journal: &journal, reviewed: reviewed)
            precondition(changed)
            let stored = SCPreferencesGetValue(prefs, "NetworkServices" as CFString) as! [String: [String: Any]]
            var next = root
            next["NetworkServices"] = stored
            try PropertyListSerialization.data(fromPropertyList: next, format: .xml, options: 0).write(to: file)
            journal.finish(ids)
            try journal.save(to: backup)
            var servers: [String: [String]] = [:]
            for entry in stored.values {
                let dns = entry["DNS"] as! [String: Any]
                let name = entry["UserDefinedName"] as! String
                if name == "Empty DNS" {
                    precondition(dns["SearchDomains"] == nil)
                    if target == nil { precondition(dns.isEmpty) }
                } else {
                    precondition(dns["SearchDomains"] as? [String] == ["test.example"])
                }
                servers[name] = dns["ServerAddresses"] as? [String] ?? []
            }
            return servers
        }

        let one = ["192.0.2.99", "2001:db8::1"]
        let two = ["203.0.113.42"]
        for target in [one, two] {
            let state = try run(target)
            precondition(state["Wi-Fi"] == target && state["Ethernet"] == target)
            precondition(state["Empty DNS"] == target)
            for name in ["Tunnel", "Internal", "Disabled DNS"] {
                precondition(state[name] == ["192.0.2.1"])
            }
        }
        let state = try run(nil)
        precondition(state["Wi-Fi"] == [] && state["Ethernet"] == ["192.0.2.1"])
        precondition(state["Tunnel"] == ["192.0.2.1"])
        print("Isolated macOS preferences apply, switch and restore passed")
    }
}
