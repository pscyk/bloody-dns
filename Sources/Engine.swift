import Foundation

enum Engine {
    typealias Entry = (UnsafePointer<UInt8>?, Int, UnsafeMutablePointer<UInt8>?, Int) -> UInt64
    static func run<Input: Encodable, Output: Decodable>(_ input: Input, _ entry: Entry) throws -> Output {
        let data = try JSONEncoder().encode(input)
        var buffer = [UInt8](repeating: 0, count: 65536)
        let count = data.withUnsafeBytes { raw in
            buffer.withUnsafeMutableBufferPointer { out in
                entry(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, out.baseAddress, out.count)
            }
        }
        guard blood_last_trap_code() == 0, count > 0, count <= buffer.count else {
            throw PlainDNS.Failure("Bloody DNS could not safely process these settings.")
        }
        return try JSONDecoder().decode(Output.self, from: Data(buffer.prefix(Int(count))))
    }
}
