import AppKit

enum FloatFileAccess: Sendable {
    case available, missing, unreadable, notRegularFile

    @concurrent nonisolated static func check(_ file: URL, requiresRegularFile: Bool = false) async -> Self {
        let target = requiresRegularFile ? file.resolvingSymlinksInPath() : file
        do {
            let info = try target.resourceValues(forKeys: [.isRegularFileKey, .isReadableKey])
            guard info.isReadable == true else { return .unreadable }
            guard requiresRegularFile else { return .available }
            guard info.isRegularFile == true else { return .notRegularFile }
            let descriptor = open(target.path, O_RDONLY | O_NONBLOCK)
            guard descriptor >= 0 else { return errno == ENOENT || errno == ENOTDIR ? .missing : .unreadable }
            close(descriptor)
            return .available
        } catch {
            let error = error as NSError
            return error.domain == NSCocoaErrorDomain &&
                [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) ? .missing : .unreadable
        }
    }

    var message: String? {
        switch self {
        case .available: nil
        case .missing: "File moved or missing"
        case .unreadable: "File can’t be read"
        case .notRegularFile: "Choose a regular file"
        }
    }

    static func showFailure(_ title: String, for file: URL, reason: String) {
        Alerts.card(.init(symbol: "exclamationmark.circle", tint: .orange, title: title,
                          subtitle: "\(file.lastPathComponent) · \(reason)",
                          actions: [.init(id: "ok", title: "OK", prominent: true)])) { _ in }
    }
}
