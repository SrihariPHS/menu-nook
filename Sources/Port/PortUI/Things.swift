// Pictures, colours, the clipboard, other apps: what Nook asks the system for by name.

nonisolated public final class NSColor: NSObject, @unchecked Sendable {
    let rgba: RGBA
    init(_ c: RGBA) { rgba = c }
    public convenience init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { self.init(RGBA(red, green, blue, alpha)) }
    public convenience init(srgbRed r: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { self.init(RGBA(r, green, blue, alpha)) }
    public convenience init(white: CGFloat, alpha: CGFloat) { self.init(RGBA(white, white, white, alpha)) }
    public convenience init(_ c: Color) { self.init(MainActor.assumeIsolated { c.resolve(EnvironmentValues()) }) }
    public static let clear = NSColor(.zero), white = NSColor(RGBA(1, 1, 1)), black = NSColor(RGBA(0, 0, 0)), windowBackgroundColor = NSColor(RGBA(0.13, 0.13, 0.135)), labelColor = NSColor(RGBA(1, 1, 1, 0.85)), controlAccentColor = NSColor(RGBA(0, 0.478, 1)), secondaryLabelColor = NSColor(RGBA(1, 1, 1, 0.55)), separatorColor = NSColor(RGBA(1, 1, 1, 0.1)), textBackgroundColor = NSColor(RGBA(0.12, 0.12, 0.12)), systemRed = NSColor(RGBA(1, 0.26, 0.27)), systemOrange = NSColor(RGBA(1, 0.57, 0.19)), systemYellow = NSColor(RGBA(1, 0.84, 0)), systemGreen = NSColor(RGBA(0.19, 0.82, 0.35)), systemBlue = NSColor(RGBA(0, 0.57, 1)), systemPurple = NSColor(RGBA(0.86, 0.2, 0.95)), systemPink = NSColor(RGBA(1, 0.22, 0.37)), systemGray = NSColor(RGBA(0.56, 0.56, 0.58))
    public func withAlphaComponent(_ a: CGFloat) -> NSColor { NSColor(RGBA(rgba.r, rgba.g, rgba.b, a)) }
    public func blended(withFraction f: CGFloat, of o: NSColor) -> NSColor? { NSColor(rgba + (o.rgba - rgba).scaled(by: f)) }
    public func usingColorSpace(_ s: NSColorSpace) -> NSColor? { self }
    public var redComponent: CGFloat { rgba.r }
    public var greenComponent: CGFloat { rgba.g }
    public var blueComponent: CGFloat { rgba.b }
    public var alphaComponent: CGFloat { rgba.a }
    public var cgColor: CGColor { CGColor(red: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a) }
}
nonisolated public final class NSColorSpace: NSObject, Sendable { public static let sRGB = NSColorSpace(), deviceRGB = NSColorSpace() }
extension Color { public init(nsColor c: NSColor) { self.init(c.rgba) }; public init(_ c: NSColor) { self.init(c.rgba) } }

nonisolated public final class NSFont: NSObject, @unchecked Sendable {
    public struct Weight: Hashable, Sendable { let value: Int; public static let ultraLight = Self(value: 200), light = Self(value: 300), regular = Self(value: 400), medium = Self(value: 500), semibold = Self(value: 600), bold = Self(value: 700), heavy = Self(value: 800) }
    public let pointSize: CGFloat
    let weight: Int, design: Font.Design, mono: Bool
    init(_ s: CGFloat, _ w: Int, _ d: Font.Design = .default, mono: Bool = false) { (pointSize, weight, design, self.mono) = (s, w, d, mono) }
    public static func systemFont(ofSize s: CGFloat, weight: Weight = .regular) -> NSFont { .init(s, weight.value) }
    public static func boldSystemFont(ofSize s: CGFloat) -> NSFont { .init(s, 700) }
    public static func monospacedDigitSystemFont(ofSize s: CGFloat, weight: Weight) -> NSFont { .init(s, weight.value, mono: true) }
    public static func monospacedSystemFont(ofSize s: CGFloat, weight: Weight) -> NSFont { .init(s, weight.value, .monospaced) }
    public static var smallSystemFontSize: CGFloat { 11 }
    public static var systemFontSize: CGFloat { 13 }
    var resolved: ResolvedFont { .init(size: pointSize, weight: weight, design: design, wide: 1, italic: false, mono: mono) }
}
extension NSAttributedString.Key { public static let _portFont = NSAttributedString.Key("PortFont"), _portColor = NSAttributedString.Key("PortColor") }
extension NSAttributedString.Key { public static let font = _portFont, foregroundColor = _portColor }
extension NSString {
    @MainActor public func size(withAttributes a: [NSAttributedString.Key: Any]? = nil) -> CGSize {
        let f = (a?.values.first { $0 is NSFont } as? NSFont ?? .systemFont(ofSize: 13)).resolved
        return TextCache.layout([TextRun(text: String(describing: self), font: f, color: nil)], TextShape(width: .infinity, lines: 1, align: .leading, cut: .tail, spacing: 0)).size
    }
}

nonisolated public final class NSImage: NSObject, @unchecked Sendable {
    public struct Name: Hashable, ExpressibleByStringLiteral, Sendable { let s: String; public init(stringLiteral v: String) { s = v }; public init(_ v: String) { s = v } }
    public struct SymbolConfiguration: Sendable { public init(pointSize: CGFloat, weight: NSFont.Weight) {}; public init(paletteColors: [NSColor]) {}; public init(hierarchicalColor: NSColor) {}; public func applying(_ o: Self) -> Self { self } }
    let picture: Picture?, symbolName: String?
    public var size: NSSize, isTemplate = false, accessibilityDescription: String?
    init(picture: Picture?, size: NSSize, symbol: String? = nil) { (self.picture, self.size, symbolName) = (picture, size, symbol) }
    public override init() { (picture, size, symbolName) = (nil, .zero, nil) }
    public convenience init?(systemSymbolName s: String, accessibilityDescription: String?) { self.init(picture: nil, size: .init(width: 16, height: 16), symbol: s) }
    public convenience init?(data: Data) {
        if data.first == 60, let s = String(data: data, encoding: .utf8), s.contains("<svg"), let o = Path.outline(svg: s) { self.init(picture: o, size: o.size); return }
        guard let p = _Platform.picture(data) else { return nil }; self.init(picture: p, size: p.size) }
    public convenience init?(contentsOf u: URL) { guard let d = try? Data(contentsOf: u) else { return nil }; self.init(data: d) }
    public convenience init?(contentsOfFile p: String) { self.init(contentsOf: URL(fileURLWithPath: p)) }
    public convenience init(cgImage i: CGImage, size: NSSize) { self.init(picture: _Platform.picture(i), size: size == .zero ? .init(width: i.width, height: i.height) : size) }
    /// A picture made of one shape.
    public convenience init(path: Path, size: NSSize) { self.init(picture: Outline(path, size), size: size) }
    var ink: RGBA?
    /// Its shape in white, whatever its own colours.
    public func _white(_ s: CGSize) -> NSImage { let i = NSImage(picture: picture, size: s, symbol: symbolName); i.ink = .init(1, 1, 1); return i }
    public func withSymbolConfiguration(_ c: SymbolConfiguration) -> NSImage? { self }
    public override func copy() -> Any { NSImage(picture: picture, size: size, symbol: symbolName) }
}

nonisolated public final class NSPasteboard: NSObject, @unchecked Sendable {
    public struct Name: Hashable, Sendable { let s: String; public init(_ v: String) { s = v }; public static let general = Name("general"), drag = Name("drag") }
    public struct PasteboardType: Hashable, Sendable, RawRepresentable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }; public init(_ s: String) { rawValue = s }; public static let string = Self("public.utf8-plain-text"), fileURL = Self("public.file-url"), URL = Self("public.url"), png = Self("public.png"), tiff = Self("public.tiff"), html = Self("public.html"), rtf = Self("public.rtf"), color = Self("com.apple.cocoa.pasteboard.color"), pdf = Self("com.adobe.pdf") }
    public struct ReadingOptionKey: Hashable, Sendable { let s: String; public static let urlReadingFileURLsOnly = Self(s: "files"), urlReadingContentsConformToTypes = Self(s: "types") }
    public static let general = NSPasteboard(.general)
    let name: Name
    /// What something being dragged brings with it.
    var held: (text: String?, files: [URL])?
    init(_ n: Name) { name = n }
    public convenience init(name: Name) { self.init(name) }
    public var changeCount: Int { MainActor.assumeIsolated { _Platform.clipCount() } }
    @discardableResult public func clearContents() -> Int { MainActor.assumeIsolated { _Platform.clipClear() }; return changeCount }
    @discardableResult public func setString(_ s: String, forType t: PasteboardType) -> Bool { MainActor.assumeIsolated { _Platform.clipSet(text: s) } }
    @discardableResult public func setData(_ d: Data?, forType t: PasteboardType) -> Bool { guard let d, t == .png || t == .tiff else { return false }; return MainActor.assumeIsolated { _Platform.clipSet(png: d) } }
    public func string(forType t: PasteboardType) -> String? { if let held { return t == .fileURL ? held.files.first?.absoluteString : held.text }; return MainActor.assumeIsolated { _Platform.clipText() } }
    public func data(forType t: PasteboardType) -> Data? { held != nil ? nil : t == .png || t == .tiff ? MainActor.assumeIsolated { _Platform.clipPNG() } : nil }
    public var types: [PasteboardType]? { if let held { return (held.files.isEmpty ? [] : [.fileURL]) + (held.text == nil ? [] : [.string]) }; return MainActor.assumeIsolated { _Platform.clipTypes() } }
    public func availableType(from l: [PasteboardType]) -> PasteboardType? { let t = types ?? []; return l.first(where: t.contains) }
    public var pasteboardItems: [NSPasteboardItem]? { .init(repeating: NSPasteboardItem(), count: max(files.count, string(forType: .string) == nil ? 0 : 1)) }
    public var files: [URL] { held?.files ?? MainActor.assumeIsolated { _Platform.clipFiles() } }
    public func readObjects(forClasses c: [AnyClass], options: [ReadingOptionKey: Any]? = nil) -> [Any]? {
        if c.contains(where: { $0 == NSURL.self }) { let f = files; if !f.isEmpty || options?[.urlReadingFileURLsOnly] != nil { return f }; return string(forType: .string).flatMap { URL(string: $0) }.map { [$0] } }
        return string(forType: .string).map { [$0] }
    }
    @discardableResult public func writeObjects(_ o: [Any]) -> Bool {
        let f = o.compactMap { $0 as? URL ?? ($0 as? NSURL).map { $0 as URL } }.filter(\.isFileURL)
        return MainActor.assumeIsolated { if !f.isEmpty { return _Platform.clipSet(files: f) }; if let s = o.first as? String { return _Platform.clipSet(text: s) }; return false }
    }
}
nonisolated public final class NSPasteboardItem: NSObject {}
/// A picture's bytes. Windows hands Nook pictures as PNG already.
nonisolated public final class NSBitmapImageRep: NSObject {
    public enum FileType: Sendable { case png, tiff, jpeg }
    public struct PropertyKey: Hashable, Sendable {}
    private let data: Data
    public init?(data d: Data) { guard d.count > 24, d.starts(with: [137, 80, 78, 71]) else { return nil }; data = d }
    public func representation(using: FileType, properties: [PropertyKey: Any]) -> Data? { data }
}
public final class NSItemProvider: NSObject {
    public private(set) var file: URL?, text: String?
    public override init() {}
    public init(object: Any) { if let u = object as? URL ?? (object as? NSURL).map({ $0 as URL }) { file = u.isFileURL ? u : nil; text = u.isFileURL ? nil : u.absoluteString } else if let s = object as? String ?? (object as? NSString).map({ String(describing: $0) }) { text = s } }
    public init?(contentsOf u: URL?) { guard let u else { return nil }; file = u }
    public var suggestedName: String?
    public enum Visibility: Sendable { case all, ownProcess }
    var own: [String: Data] = [:]
    public func registerDataRepresentation(forTypeIdentifier t: String, visibility: Visibility, loadHandler: @escaping (@escaping (Data?, Error?) -> Void) -> Progress?) { _ = loadHandler { d, _ in self.own[t] = d } }
    @discardableResult public func loadDataRepresentation(forTypeIdentifier t: String, completionHandler: @escaping (Data?, Error?) -> Void) -> Progress { completionHandler(own[t], nil); return Progress(totalUnitCount: 1) }
}
#if canImport(Darwin)
@_exported import UniformTypeIdentifiers
#else
nonisolated public struct UTType: Hashable, Sendable {
    public let identifier: String
    public init(exportedAs s: String, conformingTo: UTType? = nil) { identifier = s }
    public init(importedAs s: String, conformingTo: UTType? = nil) { identifier = s }
    public init?(_ s: String) { identifier = s }
    public init?(filenameExtension e: String) { switch e.lowercased() { case "png", "jpg", "jpeg", "gif", "webp", "heic", "bmp", "tiff": identifier = "public.image"; case "mp4", "mov", "m4v", "mkv", "webm", "avi": identifier = "public.movie"; case "pdf": identifier = "com.adobe.pdf"; case "mp3", "m4a", "wav", "flac", "aac": identifier = "public.audio"; case "txt", "md": identifier = "public.plain-text"; case "zip", "7z", "rar", "gz", "tar": identifier = "public.archive"; case "iso", "dmg", "vhdx": identifier = "public.disk-image"; case "xlsx", "xls", "csv", "numbers", "ods": identifier = "public.spreadsheet"; case "pptx", "ppt", "key", "odp": identifier = "public.presentation"; case "swift", "py", "js", "ts", "c", "cpp", "h", "rs", "java", "cs", "html", "css", "sh", "ps1": identifier = "public.source-code"; case "ttf", "otf", "woff", "woff2": identifier = "public.font"; case "exe", "msi", "lnk", "app": identifier = "app"; case "json": identifier = "public.json"; default: return nil } }
    public static let pdf = Self(exportedAs: "com.adobe.pdf"), fileURL = Self(exportedAs: "public.file-url"), url = Self(exportedAs: "public.url"), text = Self(exportedAs: "public.text"), plainText = Self(exportedAs: "public.plain-text"), image = Self(exportedAs: "public.image"), png = Self(exportedAs: "public.png"), movie = Self(exportedAs: "public.movie"), video = Self(exportedAs: "public.movie"), audio = Self(exportedAs: "public.audio"), audiovisualContent = Self(exportedAs: "public.movie"), json = Self(exportedAs: "public.json"), data = Self(exportedAs: "public.data"), item = Self(exportedAs: "public.item"), folder = Self(exportedAs: "public.folder"), applicationBundle = Self(exportedAs: "app"), application = Self(exportedAs: "app")
    public static let archive = Self(exportedAs: "public.archive"), diskImage = Self(exportedAs: "public.disk-image"), spreadsheet = Self(exportedAs: "public.spreadsheet"), presentation = Self(exportedAs: "public.presentation"), sourceCode = Self(exportedAs: "public.source-code"), font = Self(exportedAs: "public.font")
    public func conforms(to t: UTType) -> Bool { identifier == t.identifier }
}
#endif
public final class NSSound: NSObject { public struct Name: Sendable { let s: String; public init(_ v: String) { s = v } }; let name: String; public var volume: Float = 1; public init?(named n: String) { name = n }; public init?(contentsOfFile p: String, byReference: Bool) { name = p }; @discardableResult public func play() -> Bool { _Platform.sound(name); return true }; public func stop() -> Bool { true }; public static func beep() { _Platform.sound("") } }
public func NSBeep() { _Platform.sound("") }

public final class NSRunningApplication: NSObject {
    public let bundleIdentifier: String?, localizedName: String?, processIdentifier: Int32, bundleURL: URL?
    public convenience init?(processIdentifier p: Int32) { guard let a = _Platform.running().first(where: { $0.processIdentifier == p }) else { return nil }; self.init(id: a.bundleIdentifier, name: a.localizedName, pid: p, url: a.bundleURL) }
    init(id: String?, name: String?, pid: Int32, url: URL?) { (bundleIdentifier, localizedName, processIdentifier, bundleURL) = (id, name, pid, url) }
    public var icon: NSImage? { bundleURL.flatMap { NSWorkspace.shared.icon(forFile: $0.path) } }
    public var isTerminated: Bool { Windows.isHere && !Windows.values("app.alive", ["id": Int(processIdentifier)]).yes("on") }
    public var isHidden: Bool { false }
    public var isFinishedLaunching: Bool { true }
    @discardableResult public func hide() -> Bool { Windows.call("app.hide", ["id": Int(processIdentifier)]) != nil }
    public var isActive: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == processIdentifier }
    public var activationPolicy: NSApplication.ActivationPolicy { .regular }
    @discardableResult public func activate() -> Bool { _Platform.activate(processIdentifier) }
    @discardableResult public func terminate() -> Bool { Windows.call("app.close", ["id": Int(processIdentifier)]) != nil }
    public static var current: NSRunningApplication { .init(id: "app.nook.Nook", name: "Nook", pid: ProcessInfo.processInfo.processIdentifier, url: Bundle.main.executableURL) }
    public static func runningApplications(withBundleIdentifier id: String) -> [NSRunningApplication] { NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == id } }
}
public final class NSWorkspace: NSObject {
    public static let shared = NSWorkspace()
    public let notificationCenter = NotificationCenter()
    public final class OpenConfiguration { public init() {}; public var activates = true, arguments: [String] = [], addsToRecentItems = true, hides = false, createsNewApplicationInstance = false, promptsUserIfNeeded = true }
    @discardableResult public func open(_ u: URL) -> Bool { _Platform.open(u); return true }
    public func open(_ u: URL, configuration: OpenConfiguration, completionHandler: ((NSRunningApplication?, Error?) -> Void)? = nil) { _Platform.open(u); completionHandler?(nil, nil) }
    public func open(_ u: [URL], withApplicationAt a: URL, configuration: OpenConfiguration, completionHandler: ((NSRunningApplication?, Error?) -> Void)? = nil) { u.forEach { _Platform.open($0) }; completionHandler?(nil, nil) }
    public func urlsForApplications(toOpen u: URL) -> [URL] { urlForApplication(toOpen: u).map { [$0] } ?? [] }
    public func openApplication(at u: URL, configuration: OpenConfiguration, completionHandler: ((NSRunningApplication?, Error?) -> Void)? = nil) { _Platform.open(u); completionHandler?(nil, nil) }
    /// Opens a program and waits until Windows has started it.
    @discardableResult public func openApplication(at u: URL, configuration c: OpenConfiguration) async throws -> NSRunningApplication {
        let v = await Windows.ask("app.open", ["path": u.path, "arguments": c.arguments, "quiet": c.hides || !c.activates]) as? Windows.Values ?? [:]
        guard let pid = v.whole("id") else { throw NSError(domain: NSCocoaErrorDomain, code: 4, userInfo: [NSLocalizedDescriptionKey: v.text("error") ?? "Windows couldn’t open it."]) }
        return NSRunningApplication(id: u.path, name: u.deletingPathExtension().lastPathComponent, pid: Int32(pid), url: u)
    }
    public func recycle(_ u: [URL], completionHandler: (([URL: URL], Error?) -> Void)? = nil) { Windows.call("file.bin", ["files": u.map(\.path)]); completionHandler?([:], nil) }
    public func urlForApplication(withBundleIdentifier id: String) -> URL? { _Platform.app(id) }
    public func urlForApplication(toOpen u: URL) -> URL? { _Platform.browser() }
    public func icon(forFile p: String) -> NSImage { _Platform.icon(p) ?? NSImage(picture: nil, size: .init(width: 32, height: 32), symbol: "doc") }
    public func icon(for t: UTType) -> NSImage { NSImage(picture: nil, size: .init(width: 32, height: 32), symbol: "doc") }
    public func activateFileViewerSelecting(_ u: [URL]) { u.first.map(_Platform.reveal) }
    @discardableResult public func selectFile(_ p: String?, inFileViewerRootedAtPath: String) -> Bool { p.map { _Platform.reveal(URL(fileURLWithPath: $0)) }; return true }
    public var runningApplications: [NSRunningApplication] { _Platform.running() }
    public var frontmostApplication: NSRunningApplication? { _Platform.front() }
    public var menuBarOwningApplication: NSRunningApplication? { frontmostApplication }
    public var accessibilityDisplayShouldReduceMotion: Bool { _Platform.stillness }
    public var accessibilityDisplayShouldIncreaseContrast: Bool { false }
    public var accessibilityDisplayShouldReduceTransparency: Bool { _Platform.solid }
    public static let didActivateApplicationNotification = Notification.Name("NSWorkspaceDidActivate"), didDeactivateApplicationNotification = Notification.Name("NSWorkspaceDidDeactivate"), didLaunchApplicationNotification = Notification.Name("NSWorkspaceDidLaunch"), didTerminateApplicationNotification = Notification.Name("NSWorkspaceDidTerminate"), didWakeNotification = Notification.Name("NSWorkspaceDidWake"), willSleepNotification = Notification.Name("NSWorkspaceWillSleep"), activeSpaceDidChangeNotification = Notification.Name("NSWorkspaceSpace"), screensDidSleepNotification = Notification.Name("NSWorkspaceScreensSleep"), screensDidWakeNotification = Notification.Name("NSWorkspaceScreensWake"), accessibilityDisplayOptionsDidChangeNotification = Notification.Name("NSWorkspaceAccessibility"), sessionDidBecomeActiveNotification = Notification.Name("NSWorkspaceSessionActive"), sessionDidResignActiveNotification = Notification.Name("NSWorkspaceSessionResign")
    public static let applicationUserInfoKey = "NSWorkspaceApplicationKey"
}

public protocol NSApplicationDelegate: AnyObject { func applicationDidFinishLaunching(_ n: Notification); func application(_ a: NSApplication, open urls: [URL]); func applicationWillTerminate(_ n: Notification) }
extension NSApplicationDelegate { public func applicationDidFinishLaunching(_ n: Notification) {}; public func application(_ a: NSApplication, open urls: [URL]) {}; public func applicationWillTerminate(_ n: Notification) {} }
public final class NSApplication: NSResponder {
    public enum ActivationPolicy: Int, Sendable { case regular, accessory, prohibited }
    public struct TerminateReply: Sendable { public static let terminateNow = Self() }
    public static let shared = NSApplication()
    public weak var delegate: NSApplicationDelegate?
    public var servicesProvider: Any?
    public var currentEvent: NSEvent?, isActive = false, appearance: NSAppearance?, mainMenu: NSMenu?, applicationIconImage: NSImage! = NSImage(picture: nil, size: .init(width: 64, height: 64), symbol: "book.closed.fill")
    public var isFullKeyboardAccessEnabled: Bool { false }
    public var effectiveAppearance: NSAppearance { NSAppearance(named: .darkAqua)! }
    public var windows: [NSWindow] { NSWindow.all }
    public var keyWindow: NSWindow? { NSWindow.all.first { $0.isKeyWindow } }
    public var mainWindow: NSWindow? { keyWindow }
    public func activate(ignoringOtherApps: Bool = true) {}
    public func deactivate() {}
    public func hide(_ s: Any?) {}
    public func yieldActivation(to a: NSRunningApplication) {}
    @discardableResult public func setActivationPolicy(_ p: ActivationPolicy) -> Bool { true }
    public func activationPolicy() -> ActivationPolicy { .regular }
    public func postEvent(_ e: NSEvent, atStart: Bool) {}
    public func run() { _Platform.run() }
    public func terminate(_ s: Any?) { delegate?.applicationWillTerminate(Notification(name: Self.willTerminateNotification)); NotificationCenter.default.post(name: Self.willTerminateNotification, object: self); _Platform.quit() }
    public func sendAction(_ a: Selector, to: Any?, from: Any?) -> Bool { false }
    public func requestUserAttention(_ t: Int) -> Int { 0 }
    public static let willTerminateNotification = Notification.Name("NSApplicationWillTerminate"), didChangeScreenParametersNotification = Notification.Name("NSApplicationScreens"), didBecomeActiveNotification = Notification.Name("NSApplicationActive"), didResignActiveNotification = Notification.Name("NSApplicationResign"), didFinishLaunchingNotification = Notification.Name("NSApplicationLaunched")
}
public let NSApp: NSApplication! = NSApplication.shared
