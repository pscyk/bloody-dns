import Foundation

// The program's window, event loop and all controls live in Blood.
// Pass a typed C callback so native services remain independent of the UI.
@main
enum Launcher {
    typealias Callback = @convention(c) (UnsafePointer<UInt8>?, Int, UnsafeMutablePointer<UInt8>?, Int) -> UInt64
    static func main() {
        let callback: Callback = bdRequest
        let result = bd_run(unsafeBitCast(callback, to: UInt64.self))
        if blood_last_trap_code() != 0 {
            if let message = blood_last_trap_msg() { fputs(message, stderr) }
            exit(1)
        }
        exit(Int32(result))
    }
}
