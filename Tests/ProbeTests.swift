import Foundation

@main
enum ProbeTests {
    static func main() async throws {
        let query = Probe.question(0x1234)
        var reply = query
        reply[2] = 0x81
        reply[3] = 0x80
        reply[7] = 1
        reply += Data([0xc0,12, 0,1, 0,1, 0,0,0,60, 0,4, 192,0,2,1])
        precondition(Probe.valid(reply, id: 0x1234))
        for n in 0..<reply.count {
            precondition(!Probe.valid(reply.prefix(n), id: 0x1234))
        }
        for index in [0,2,3,5,7,12,25,28,29,30,32,34,40] {
            var invalid = reply
            invalid[index] ^= index == 2 ? 2 : 1
            precondition(!Probe.valid(invalid, id: 0x1234))
        }
        var multiple = reply
        multiple[7] = 2
        multiple.append(reply.dropFirst(query.count))
        precondition(Probe.valid(multiple, id: 0x1234))
        for n in reply.count..<multiple.count {
            precondition(!Probe.valid(multiple.prefix(n), id: 0x1234))
        }
        var badLength = multiple
        badLength[reply.count + 11] = 3
        precondition(!Probe.valid(badLength, id: 0x1234))
        var reserved = reply
        reserved[3] |= 0x40
        precondition(!Probe.valid(reserved, id: 0x1234))
        var uncompressed = reply
        uncompressed.replaceSubrange(29..<31, with: query[12..<25])
        precondition(Probe.valid(uncompressed, id: 0x1234))
        var count = reply
        count[6] = 255
        count[7] = 255
        precondition(!Probe.valid(count, id: 0x1234))
        let failed = await Probe.check(["192.0.2.1", "invalid"])
        precondition(failed.isEmpty)
        print("Offline DNS probe tests passed")
        guard CommandLine.arguments.contains("--live") else { return }
        let results = await Probe.check(["94.140.14.14", "94.140.15.15"])
        print("Direct queries in ms", results)
        precondition(results.count == 2)
    }
}
