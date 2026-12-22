import Foundation

/// What was let go of leaves its memory free but still counted as Nook's until the allocator hands it back. macOS is
/// asked to, off the main thread; elsewhere it happens by itself.
enum Memory {
    static func giveBack() {
        #if canImport(Darwin)
        DispatchQueue.global(qos: .utility).async { _ = malloc_zone_pressure_relief(nil, 0) }
        #endif
    }
}
