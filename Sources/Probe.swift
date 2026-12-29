import Foundation
import Network

/// Each UDP socket and its timeout share one queue. All checks are opt-in.
final class Probe: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Bloody DNS probe")
    private let connection: NWConnection
    private var completion: CheckedContinuation<Int?, Never>?
    private let id = UInt16.random(in: 0...65535)

    private init(_ ip: String) {
        connection = NWConnection(host: .init(ip), port: 53, using: .udp)
    }

    static func check(_ servers: [String]) async -> [String: Int] {
        guard (1...8).contains(servers.count), servers.allSatisfy(PlainDNS.valid) else { return [:] }
        return await withTaskGroup(of: (String, Int?).self) { group in
            for ip in servers {
                group.addTask {
                    if let ms = await Probe(ip).run() { return (ip, ms) }
                    // An isolated lost UDP packet should not mark a resolver as down.
                    return (ip, await Probe(ip).run())
                }
            }
            var results: [String: Int] = [:]
            for await (ip, ms) in group { results[ip] = ms }
            return results
        }
    }

    static func question(_ id: UInt16) -> Data {
        var bytes = [UInt8](repeating: 0, count: 29)
        let n = roam_question(id, &bytes, 29)
        return n == 29 ? Data(bytes) : Data()
    }

    static func valid(_ data: Data, id: UInt16) -> Bool {
        data.withUnsafeBytes { roam_answer($0.bindMemory(to: UInt8.self).baseAddress, $0.count, id) }
    }

    private func run() async -> Int? {
        let start = DispatchTime.now().uptimeNanoseconds
        return await withCheckedContinuation { result in
            completion = result
            queue.asyncAfter(deadline: .now() + 2.5) { self.finish(nil) }
            connection.stateUpdateHandler = { [self] state in
                switch state {
                case .ready:
                    let data = Probe.question(id)
                    guard !data.isEmpty else { return finish(nil) }
                    connection.send(content: data, completion: .contentProcessed { [self] error in
                        guard error == nil else { return finish(nil) }
                        connection.receiveMessage { [self] response, _, complete, receiveError in
                            guard receiveError == nil, complete, let response,
                                  Probe.valid(response, id: id) else { return finish(nil) }
                            finish(max(1, Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)))
                        }
                    })
                case .failed, .cancelled: finish(nil)
                default: break
                }
            }
            connection.start(queue: queue)
        }
    }

    private func finish(_ time: Int?) {
        guard let completion else { return }
        self.completion = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        completion.resume(returning: time)
    }
}
