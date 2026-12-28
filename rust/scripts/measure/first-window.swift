// Starts a program and says how long until its first window is on screen, in milliseconds, and its process number.
import CoreGraphics
import Foundation
func windows(_ pid: Int32) -> [Double] {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[CFString: Any]] ?? []
    return all.filter { $0[kCGWindowOwnerPID] as? Int32 == pid }.map { ($0[kCGWindowBounds] as? [String: Double])?["Height"] ?? 0 }
}
// With a process number instead: how tall its tallest window is, which says whether the notch is open.
if let pid = Int32(CommandLine.arguments[1]) { print(Int(windows(pid).max() ?? 0)); exit(0) }
let p = Process()
p.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
p.standardOutput = FileHandle.nullDevice
p.standardError = FileHandle.nullDevice
let start = DispatchTime.now()
try p.run()
while true {
    let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
    if !windows(p.processIdentifier).isEmpty || ms > 10_000 {
        print(p.processIdentifier, String(format: "%.0f", ms))
        exit(0)
    }
    usleep(2000)
}
