import Foundation
import NookCore
import Security
import WebKit

/// Sites such as WhatsApp ask WebKit to keep encryption keys, and WebKit wraps those in one key of
/// its own. Left to itself it puts that in the login keychain under Nook's signature, so macOS asks
/// for a password after every update. Nook hands WebKit a key from its own folder instead, readable
/// only by you, and nobody is asked anything.
enum WebKey {
    /// AES-128, which is what WebKit expects.
    static let data: Data? = {
        let url = JSONStore<String>.appSupport("web").url.deletingPathExtension().appendingPathExtension("key")
        if let saved = try? Data(contentsOf: url), saved.count == 16 { return saved }
        var bytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        let made = Data(bytes)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Never readable by anyone else, not even while it is being written.
        guard FileManager.default.createFile(atPath: url.path, contents: made, attributes: [.posixPermissions: 0o600]) else { return nil }
        return made
    }()
}
