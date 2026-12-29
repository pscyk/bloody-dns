import Foundation
import Security
import SystemConfiguration

@main
struct PlainTests {
    static func main() throws {
        func expect(_ test: @autoclosure () throws -> Bool) throws {
            let result = try test()
            precondition(result)
        }
        let a = ["192.0.2.1", "2001:db8::1"]
        let b = ["192.0.2.2"]
        let external = ["198.51.100.10"]
        assert(a.allSatisfy(PlainDNS.valid))
        for bad in ["192.0.2.2 ", "192.0.2.2\0foo", "256.0.0.1", ":::", "dns.example", "8.8.8.8:53"] {
            assert(!PlainDNS.valid(bad))
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("backup.json")
        var journal = try PlainDNS.Journal.load(from: file)
        try expect(try journal.plan("wifi", current: external, target: a) == a)
        try expect(try journal.plan("usb", current: nil, target: a) == a)
        try journal.save(to: file)
        journal = try PlainDNS.Journal.load(from: file)
        try expect(try journal.transition("wifi", current: external).saved == nil)
        try expect(try journal.transition("wifi", current: a).saved?.original == external)
        try expect(try journal.transition("usb", current: a).saved?.original == nil)
        journal.finish(["wifi", "usb"])

        // A failed switch keeps the first provider's restore target.
        try expect(try journal.plan("wifi", current: a, target: b) == b)
        try expect(try journal.transition("wifi", current: a).saved?.applied == a)
        try expect(try journal.transition("wifi", current: b).saved?.original == external)
        try expect(try journal.plan("bridge", current: [], target: b) == b)
        journal.finish(["wifi", "bridge"])

        var edited = journal
        try expect(try edited.plan("wifi", current: a, target: nil) == a)
        edited.finish(["wifi"])
        assert(edited.saved["wifi"] == nil)
        assert(edited.saved["usb"] != nil)
        try expect(try edited.plan("usb", current: external, target: b) == b)
        edited.finish(["usb"])
        try expect(try edited.plan("usb", current: b, target: nil) == external)

        try expect(try journal.plan("wifi", current: b, target: nil) == external)
        try expect(try journal.plan("bridge", current: b, target: nil) == [])
        try expect(try journal.plan("usb", current: a, target: nil) == nil)
        journal.finish(["wifi", "usb", "bridge"])
        assert(journal.saved.isEmpty && journal.pending.isEmpty)

        // Determine whether authorization is needed before any privileged call.
        let unchanged = PlainDNS.Journal(saved: ["wifi": .init(original: a, applied: a)])
        let own = ServiceInfo(id: "wifi", name: "Wi-Fi", servers: a, managed: true, backedUp: true)
        let manual = ServiceInfo(id: "wifi", name: "Wi-Fi", servers: b, managed: false, backedUp: true)
        try expect(try !PlainDNS.requiresWrite(nil, current: [own], reviewed: [own], journal: unchanged))
        try expect(try !PlainDNS.requiresWrite(nil, current: [manual], reviewed: [manual], journal: unchanged))
        try expect(try !PlainDNS.requiresWrite(a, current: [own], reviewed: [own], journal: unchanged))
        try expect(try PlainDNS.requiresWrite(b, current: [own], reviewed: [own], journal: unchanged))
        let dhcp = PlainDNS.Journal(saved: ["wifi": .init(original: nil, applied: a)])
        try expect(try PlainDNS.requiresWrite(nil, current: [own], reviewed: [own], journal: dhcp))
        do {
            _ = try PlainDNS.requiresWrite(a, current: [manual], reviewed: [own], journal: unchanged)
            fatalError("A stale review must fail before authorization")
        } catch is PlainDNS.Failure {}
        precondition(PlainDNS.systemError("Access", code: errAuthorizationCanceled).localizedDescription.contains("canceled"))
        precondition(PlainDNS.systemError("Access", code: Int32(kSCStatusAccessError)).localizedDescription.contains("permission"))
        precondition(PlainDNS.systemError("Access", code: Int32(kSCStatusPrefsBusy)).localizedDescription.contains("try again"))

        let destination = dir.appendingPathComponent("migrated.json")
        try expect(try PlainDNS.Journal.load(from: destination, fallback: file).pending["wifi"]?.applied == a)
        try journal.save(to: destination)
        try expect(try PlainDNS.Journal.load(from: destination, fallback: file).pending.isEmpty)
        try expect(try PlainDNS.Journal.load(from: file).pending["wifi"]?.applied == a)

        try Data("malformed".utf8).write(to: file)
        do {
            _ = try PlainDNS.Journal.load(from: file)
            fatalError("Refusing an unreadable backup is required.")
        } catch is PlainDNS.Failure {}
        // Restoring a pre-existing scoped link-local address preserves its zone.
        let scoped = ["fe80::1%en123", "fe80::2%17"]
        let baseline = PlainDNS.Journal(saved: ["wifi": .init(original: scoped, applied: a)])
        try baseline.save(to: file)
        try expect(try PlainDNS.Journal.load(from: file).transition("wifi", current: a).next == scoped)
        let pristine = try Data(contentsOf: file)
        for invalid in [PlainDNS.Backup(original: ["example.org"], applied: a),
                        .init(original: ["192.0.2.1%en0"], applied: a),
                        .init(original: ["fe80::1%"], applied: a),
                        .init(original: nil, applied: []),
                        .init(original: nil, applied: ["invalid"])] {
            let corrupt = PlainDNS.Journal(pending: ["wifi": invalid])
            do {
                try corrupt.save(to: file)
                fatalError("Unreadable backups must not be written \(invalid)")
            } catch is PlainDNS.Failure {}
            try expect(try Data(contentsOf: file) == pristine)
            try JSONEncoder().encode(corrupt).write(to: destination)
            do {
                _ = try PlainDNS.Journal.load(from: destination, fallback: file)
                fatalError("Corrupt data must not be replaced by older settings")
            } catch is PlainDNS.Failure {}
        }
        if CommandLine.arguments.contains("--isolated") {
            print("Journal recovery, scoped IPv6 and corruption checks passed")
            return
        }
        let services = try PlainDNS.snapshot()
        print("Plain DNS tests passed. Eligible connection count:", services.count)
    }
}
