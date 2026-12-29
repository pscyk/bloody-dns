import Foundation

struct Favorite: Codable, Equatable {
    let name: String
    let servers: [String]
}

struct FavoritesStore {
    let defaults: UserDefaults
    let legacy: UserDefaults?

    private func decode(_ stored: Any) throws -> [Favorite] {
        guard let data = stored as? Data,
              let items = try? JSONDecoder().decode([Favorite].self, from: data),
              items.allSatisfy({ $0.servers.allSatisfy(PlainDNS.valid) }) else {
            throw PlainDNS.Failure("Saved DNS lists are unreadable. The original data was preserved.")
        }
        return items
    }

    func load() throws -> [Favorite] {
        if let data = defaults.object(forKey: "favorites") { return try decode(data) }
        guard let old = legacy?.object(forKey: "favorites") else { return [] }
        let items = try decode(old)
        // Import only once. Never overwrite or remove the earlier app's copy.
        defaults.set(old, forKey: "favorites")
        return items
    }

    func save(_ items: [Favorite]) throws {
        // A failed load must not let a later save discard unreadable lists.
        _ = try load()
        guard items.allSatisfy({ $0.servers.allSatisfy(PlainDNS.valid) }) else {
            throw PlainDNS.Failure("A saved list contains an invalid DNS address.")
        }
        defaults.set(try JSONEncoder().encode(items), forKey: "favorites")
    }
}

// A request starts an operation or returns its latest snapshot. Worker jobs
// own all callbacks to Blood so the UI entry point is never re-entered.
final class NativeBridge: @unchecked Sendable {
    struct Request: Codable {
        let action: String
        let servers: [String]
        let favorites: [Favorite]
        var reviewed: [ServiceInfo]? = nil
    }
    struct Timing: Encodable {
        let ip: String
        let ms: Int
    }
    struct Reply: Encodable {
        var services: [ServiceInfo] = []
        var route = ""
        var resolver: [String] = []
        var scoped = false
        var favorites: [Favorite] = []
        var busy = false
        var message = ""
        var error = ""
        var times: [Timing] = []
    }

    static let shared = NativeBridge(store: FavoritesStore(
        defaults: UserDefaults(suiteName: "app.bloody-dns.mac") ?? .standard,
        legacy: UserDefaults(suiteName: "app.roamdns.mac")))
    private let store: FavoritesStore
    typealias Inventory = () throws -> ([ServiceInfo], (String, [String], Bool))
    private let inventory: Inventory
    private let queue = DispatchQueue(label: "app.bloody-dns.mac.bridge")
    private var state = Reply()

    init(store: FavoritesStore, inventory: @escaping Inventory = { (try PlainDNS.snapshot(), Monitor.current()) }) {
        self.store = store
        self.inventory = inventory
    }

    // DispatchQueue.sync may run on the caller's thread. Use a handoff to
    // ensure snapshot() can safely call Blood's journal code on a worker.
    private final class Handoff: @unchecked Sendable {
        let ready = DispatchSemaphore(value: 0)
        var result = Reply()
    }

    func request(_ input: Request) -> Reply {
        let handoff = Handoff()
        queue.async {
            handoff.result = self.handle(input)
            handoff.ready.signal()
        }
        handoff.ready.wait()
        return handoff.result
    }

    private func refresh() throws {
        state.services = []
        state.route = ""
        state.resolver = []
        state.scoped = false
        (state.services, (state.route, state.resolver, state.scoped)) = try inventory()
    }

    private func handle(_ input: Request) -> Reply {
        guard !state.busy, input.action != "poll" else { return state }
        state.error = ""
        state.message = ""
        state.times = []
        do {
            switch input.action {
            case "read":
                // A damaged favorites list must never prevent DNS recovery.
                do { state.favorites = try store.load() }
                catch {
                    state.favorites = []
                    state.error = error.localizedDescription
                }
                try refresh()
            case "save":
                try store.save(input.favorites)
                state.favorites = input.favorites
            case "test", "apply", "restore":
                if input.action != "restore" {
                    guard (1...8).contains(input.servers.count), input.servers.allSatisfy(PlainDNS.valid) else {
                        throw PlainDNS.Failure("Enter one to eight valid IPv4 or IPv6 addresses.")
                    }
                }
                if input.action != "test" {
                    guard let reviewed = input.reviewed, !reviewed.isEmpty,
                          reviewed == state.services else { throw PlainDNS.changedSinceReview }
                }
                state.busy = true
                Task.detached { await self.perform(input) }
            default:
                throw PlainDNS.Failure("Unknown request.")
            }
        } catch {
            state.error = error.localizedDescription
        }
        return state
    }

    private func perform(_ input: Request) async {
        do {
            if input.action == "test" {
                let result = await Probe.check(input.servers)
                queue.async {
                    self.state.times = input.servers.map { Timing(ip: $0, ms: result[$0] ?? 0) }
                    let count = input.servers.count
                    self.state.message = count == 1
                        ? (result.isEmpty ? "Server unavailable." : "Server replied.")
                        : "\(result.count) of \(count) servers replied."
                    self.state.busy = false
                }
                return
            }
            guard let reviewed = input.reviewed else { throw PlainDNS.changedSinceReview }
            if input.action == "apply" { try PlainDNS.apply(input.servers, reviewed: reviewed) }
            else { try PlainDNS.restore(reviewed: reviewed) }
            queue.async { self.finish(input, failure: nil) }
        } catch {
            queue.async { self.finish(input, failure: error) }
        }
    }

    private func finish(_ input: Request, failure: Error?) {
        defer { state.busy = false }
        let previous = state.services
        do {
            try refresh()
            if let failure { throw failure }
            if input.action == "restore" {
                guard !state.services.contains(where: { $0.managed }) else {
                    throw PlainDNS.Failure("Some connections still need restoring.")
                }
                state.message = previous.contains(where: { $0.backedUp && !$0.managed })
                    ? "Restored DNS and kept external changes." : "Restored previous DNS settings."
            } else {
                guard !state.services.isEmpty, state.services.allSatisfy({ $0.servers == input.servers }) else {
                    throw PlainDNS.Failure("Some connections differ. Review them and try again.")
                }
                state.message = "DNS saved on all \(state.services.count) connections."
            }
        } catch {
            state.error = (failure ?? error).localizedDescription
        }
    }
}

@_cdecl("bd_request")
public func bdRequest(_ input: UnsafePointer<UInt8>?, _ length: Int,
                      _ output: UnsafeMutablePointer<UInt8>?, _ capacity: Int) -> UInt64 {
    guard let input, let output, length > 0, capacity > 0 else { return 0 }
    return autoreleasepool {
        var reply = NativeBridge.Reply()
        if let request = try? JSONDecoder().decode(NativeBridge.Request.self, from: Data(bytes: input, count: length)) {
            reply = NativeBridge.shared.request(request)
        } else {
            reply.error = "Invalid DNS request."
        }
        guard let data = try? JSONEncoder().encode(reply), data.count <= capacity else { return 0 }
        data.copyBytes(to: output, count: data.count)
        return UInt64(data.count)
    }
}
