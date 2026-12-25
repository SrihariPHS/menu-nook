import Foundation

/// The programs inside Nook that run only while they are wanted. Each is told to go by closing its input, which also happens if
/// Nook itself stops, so none can be left behind. One that doesn't listen is ended.
enum Helpers {
    private final class Leaving { let process: Process; var next: (() -> Void)?; init(_ p: Process) { process = p } }
    private static var leaving: [String: Leaving] = [:]

    static func leave(_ name: String, _ process: Process, _ input: FileHandle?) {
        let one = Leaving(process), id = ObjectIdentifier(one)
        leaving[name] = one
        process.terminationHandler = { _ in Task { @MainActor in gone(name, id) } }
        try? input?.close()
        // It may have gone before anyone was listening.
        guard process.isRunning else { return gone(name, id) }
        for (after, hard) in [(3.0, false), (5.0, true)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { MainActor.assumeIsolated { if leaving[name] === one, process.isRunning { stop(process, hard: hard) } } }
        }
    }
    private static func gone(_ name: String, _ id: ObjectIdentifier) {
        guard let one = leaving[name], ObjectIdentifier(one) == id else { return }
        leaving[name] = nil
        one.next?()
    }
    private static func stop(_ p: Process, hard: Bool) {
        #if PORT
        p.terminate()
        #else
        kill(p.processIdentifier, hard ? SIGKILL : SIGTERM)
        #endif
    }

    /// Off and straight back on: the new one waits until the last one has let go of its port and its files. Only the newest
    /// wish counts, and nil takes it back. False when there is nothing to wait for.
    @discardableResult
    static func wait(_ name: String, then next: (() -> Void)?) -> Bool {
        guard let one = leaving[name] else { return false }
        one.next = next
        return true
    }
}
