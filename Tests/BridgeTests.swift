import Foundation

@main
struct BridgeTests {
    static func main() throws {
        // No real app domain is read or written by migration and save tests.
        let key = "test.\(UUID().uuidString)"
        let legacy = UserDefaults(suiteName: key + ".legacy")!
        let current = UserDefaults(suiteName: key)!
        defer {
            legacy.removePersistentDomain(forName: key + ".legacy")
            current.removePersistentDomain(forName: key)
        }
        let fixture = [Favorite(name: "Local", servers: ["192.0.2.1", "2001:db8::1"])]
        let old = try JSONEncoder().encode(fixture)
        legacy.set(old, forKey: "favorites")
        let store = FavoritesStore(defaults: current, legacy: legacy)
        let service = ServiceInfo(id: "test-id", name: "Wi-Fi", servers: ["192.0.2.1"], managed: true, backedUp: true)
        let bridge = NativeBridge(store: store) { ([service], (service.id, service.servers, false)) }
        func ask(_ action: String, _ ips: [String] = [], _ favorites: [Favorite] = []) -> NativeBridge.Reply {
            bridge.request(.init(action: action, servers: ips, favorites: favorites))
        }
        let migrated = try store.load()
        precondition(migrated == fixture)
        let initial = ask("read")
        precondition(initial.error.isEmpty && initial.favorites == fixture)
        let copy = try JSONDecoder().decode([Favorite].self, from: current.data(forKey: "favorites")!)
        precondition(copy == fixture)
        let first = try JSONSerialization.jsonObject(with: JSONEncoder().encode(initial)) as! [String: Any]
        let keys: Set<String> = ["services", "route", "resolver", "scoped", "favorites", "busy", "message", "error", "times"]
        precondition(Set(first.keys) == keys)
        for service in first["services"] as! [[String: Any]] {
            precondition(Set(service.keys) == ["id", "name", "servers", "managed", "backedUp"])
        }
        precondition(ask("save").favorites.isEmpty)
        let removed = try store.load()
        precondition(removed.isEmpty && legacy.data(forKey: "favorites") == old)
        precondition(ask("save", [], fixture).favorites == fixture)

        // Never fall back to the old list or allow the next save to erase bad data.
        for bad in [Data("{".utf8), Data(#"[{"name":"Bad","servers":["hostname"]}]"#.utf8)] {
            current.set(bad, forKey: "favorites")
            let damaged = ask("read")
            precondition(!damaged.error.isEmpty && damaged.services == [service] && damaged.favorites.isEmpty)
            precondition(!ask("save").error.isEmpty && current.data(forKey: "favorites") == bad)
        }
        current.set("wrong type", forKey: "favorites")
        precondition(!ask("read").error.isEmpty && !ask("save").error.isEmpty)
        precondition(current.string(forKey: "favorites") == "wrong type")
        current.removeObject(forKey: "favorites")
        legacy.set(Data("broken".utf8), forKey: "favorites")
        precondition(!ask("read").error.isEmpty && current.object(forKey: "favorites") == nil)
        legacy.set(old, forKey: "favorites")
        let reloaded = try store.load()
        precondition(reloaded == fixture)

        for action in ["unknown", "apply", "restore"] {
            let blocked = ask(action, ["192.0.2.1"])
            precondition(!blocked.busy && !blocked.error.isEmpty)
        }
        for ips in [[], ["192.0.2.1", "wrong"], Array(repeating: "192.0.2.1", count: 9)] {
            let blocked = ask("test", ips)
            precondition(!blocked.busy && !blocked.error.isEmpty)
        }
        let invalid = ask("test", ["invalid"])
        precondition(!invalid.busy && !invalid.error.isEmpty)
        precondition(ask("poll").error == invalid.error)
        precondition(ask("read").error.isEmpty)

        // Exercise the C ABI with a status-only poll. No account data or DNS changes.
        let poll = Array(#"{"action":"poll","servers":[],"favorites":[]}"#.utf8)
        let size = 65536
        var bytes = [UInt8](repeating: 0, count: size)
        let length = bdRequest(poll, poll.count, &bytes, size)
        precondition(length > 0 && length < size)
        let response = try JSONSerialization.jsonObject(with: Data(bytes.prefix(Int(length)))) as! [String: Any]
        precondition(Set(response.keys) == keys)
        precondition(bdRequest(poll, poll.count, &bytes, 2) == 0)
        precondition(bdRequest(nil, 1, &bytes, size) == 0)
        precondition(bdRequest(poll, 0, &bytes, size) == 0)
        precondition(bdRequest(poll, poll.count, nil, size) == 0)
        let malformed = Array(#"{"action":"poll"}"#.utf8)
        let n = bdRequest(malformed, malformed.count, &bytes, size)
        let rejected = try JSONSerialization.jsonObject(with: Data(bytes.prefix(Int(n)))) as! [String: Any]
        precondition(!(rejected["error"] as! String).isEmpty && rejected["busy"] as? Bool == false)
        print("Bridge, confirmation guards, favorites migration and reply format passed")

        guard CommandLine.arguments.contains("--live") else { return }
        let ips = ["94.140.14.14", "94.140.15.15"]
        var result = ask("test", ips)
        precondition(result.busy)
        let deadline = Date().addingTimeInterval(8)
        while result.busy && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
            result = ask("poll")
        }
        precondition(!result.busy && result.times.map(\.ip) == ips && !result.message.isEmpty)
        precondition(ask("read").times.isEmpty && ask("poll").message.isEmpty)
        print("Asynchronous test and poll passed")
    }
}
