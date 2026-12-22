import AppKit
#if !PORT
import ApplicationServices
#endif
import NookCore
import SwiftUI

/// "Remind me about this": whatever it was, with a way back to it. It becomes an ordinary to-do in Plan.
@Observable
final class Remind {
    static let shared = Remind()
    private(set) var subject: PlanAbout?
    /// What it will be called. Yours to change.
    var title = ""

    private static var plan: PlanTool? { AppModel.shared.tool("plan") as? PlanTool }

    /// `when`: typed with it, like "tomorrow 4pm". Without a time, it asks.
    static func about(_ this: PlanAbout, when: String = "") {
        if !when.isEmpty, let at = PlanInput.parse("x " + when, now: .now).remindAt { return save(this, title: this.title, at: at) }
        shared.take(this)
        AppModel.shared.notch.ask("remind")
    }
    func take(_ this: PlanAbout) { (subject, title) = (this, this.title) }

    static func save(_ this: PlanAbout, title: String, at: Date? = nil, whenApp: String? = nil) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let plan, let item = plan.add(name.isEmpty ? this.title : name, kind: .todo, parse: false) else { return }
        plan.update(item.id) { $0.about = this; $0.whenApp = whenApp; $0.setRemind(at) }
        let notch = AppModel.shared.notch, said = whenApp != nil ? "Next time you’re in \(this.app ?? "it")" : at.map { "Reminder for " + PlanTool.when($0) } ?? "Added to Plan"
        notch.answered(said, symbol: "bell.fill")
    }

    static func reply(_ p: Person) -> PlanAbout { PlanAbout(title: "Reply to \(p.name)", url: "nook://inbox/write?arg=" + p.id.uuidString, bundle: p.service.apps.first, app: p.service.apps.first == nil ? nil : p.service.name) }
    static func clip(_ c: Clip) -> PlanAbout {
        let link = c.text.flatMap { FloatURL.pastedLink($0) }
        return PlanAbout(title: String((c.text ?? c.title).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces).prefix(120)),
                         url: link?.absoluteString ?? c.files?.first.map { URL(fileURLWithPath: $0).absoluteString } ?? c.image.map { ClipboardTool.imageFolder.appendingPathComponent($0).absoluteString }, bundle: c.bundle, app: c.app)
    }
    static func file(_ url: URL) -> PlanAbout { PlanAbout(title: url.lastPathComponent, url: url.absoluteString) }

    /// The page, document or app in front of you. With Accessibility on (the menu bar tool uses it) that is
    /// the page or file itself and any words you selected; without it, the app.
    static func inFront() -> PlanAbout {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return PlanAbout(title: "") }
        let name = app.localizedName ?? "this app"
        var about = PlanAbout(title: "Go back to \(name)", bundle: app.bundleIdentifier, app: name)
        #if PORT
        let front = Windows.values("front.page")
        if let title = front.text("title"), !title.isEmpty { about.title = title }
        if let url = front.text("url") { about.url = url }
        if let words = front.text("words"), !words.isEmpty { about.title = String(words.prefix(120)) }
        #else
        guard AXIsProcessTrusted() else { return about }
        func read<T>(_ element: AXUIElement, _ what: String) -> T? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(element, what as CFString, &v) == .success ? v as? T : nil }
        let target = AXUIElementCreateApplication(app.processIdentifier)
        // An app that is busy must not hold up the notch.
        AXUIElementSetMessagingTimeout(target, 0.4)
        guard let window: AXUIElement = read(target, kAXFocusedWindowAttribute) else { return about }
        if let title: String = read(window, kAXTitleAttribute), !title.isEmpty { about.title = title }
        if let document: String = read(window, kAXDocumentAttribute), let url = URL(string: document), ["http", "https", "file"].contains(url.scheme ?? "") { about.url = document }
        if let focused: AXUIElement = read(target, kAXFocusedUIElementAttribute), let words: String = read(focused, kAXSelectedTextAttribute) {
            let words = words.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty { about.title = String(words.prefix(120)) }
        }
        #endif
        return about
    }

    /// Back to what a to-do is about. False when it has gone.
    @discardableResult
    static func open(_ about: PlanAbout) -> Bool {
        let notch = AppModel.shared.notch
        if let text = about.url, let url = URL(string: text) {
            if url.scheme == "nook" { AppModel.shared.handle(url); return true }
            if url.isFileURL, !FileManager.default.fileExists(atPath: url.path) { notch.confirm("That file has moved or been deleted", symbol: "questionmark.folder.fill"); return false }
            // A page goes back to the browser it was in.
            if !url.isFileURL, let bundle = about.bundle, bundle != "com.apple.mail", let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle), NSWorkspace.shared.urlsForApplications(toOpen: url).contains(app) {
                notch.hide()
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                return true
            }
            if NSWorkspace.shared.open(url) { notch.hide(); return true }
        }
        guard let bundle = about.bundle, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return false }
        notch.hide()
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
        return true
    }
    static func opens(_ about: PlanAbout) -> Bool { about.url != nil || about.bundle != nil }
}

/// One question: when?
struct RemindPage: View {
    private var remind: Remind { .shared }
    @State private var typed = ""
    @State private var problem = false
    @FocusState private var typing: Bool

    var body: some View {
        if let this = remind.subject {
            let at = typed.isEmpty ? nil : PlanInput.parse("x " + typed, now: .now).remindAt
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Group {
                        if let icon = this.bundle.flatMap(AppArt.icon) { ArtIcon(image: icon, size: 34) }
                        else if let url = this.url.flatMap(URL.init(string:)), url.isFileURL { FileThumb(file: url, side: 34) }
                        else { Image(systemName: "bell.fill").font(.system(size: 20, weight: .semibold)).frame(width: 34, height: 34) }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remind me about").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                        TextField("What is it?", text: Binding(get: { remind.title }, set: { remind.title = $0 })).textFieldStyle(.plain).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    }
                }
                .privacySensitive()
                HStack(spacing: 7) {
                    ForEach(RemindWhen.offered(at: .now), id: \.self) { when in HoodButton(title: when.label, symbol: Self.symbol(when), label: true) { Remind.save(this, title: remind.title, at: when.date(after: .now)) } }
                }
                HStack(spacing: 8) {
                    WellField(prompt: "Or type a time: friday 4pm", symbol: "clock", text: $typed, focus: $typing) {
                        if let at { Remind.save(this, title: remind.title, at: at) } else { withAnimation(Motion.page) { problem = true } }
                    }
                    if let at { HoodButton(title: PlanTool.when(at), symbol: "checkmark", filled: true, label: true) { Remind.save(this, title: remind.title, at: at) }.transition(.blurFade) }
                    else if let app = this.app, let bundle = this.bundle { HoodButton(title: "When I’m next in \(app)", symbol: "arrow.uturn.backward", label: true) { Remind.save(this, title: remind.title, whenApp: bundle) }.transition(.blurFade) }
                    else { HoodButton(title: "No time", symbol: "checklist", label: true) { Remind.save(this, title: remind.title) }.transition(.blurFade) }
                }
                if problem { Text("Nook couldn’t read that time. Try “tomorrow 9am” or “in 20m”.").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.orange).transition(.blurFade) }
            }
            .frame(width: 560)
            .animation(Motion.page, value: at)
            .onChange(of: typed) { problem = false }
            .onAppear { typed = "" }
            .modifier(Types(focus: $typing))
        }
    }

    private static func symbol(_ when: RemindWhen) -> String {
        switch when {
        case .hour: "clock"
        case .evening: "moon.fill"
        case .tomorrow: "sun.max.fill"
        case .monday: "calendar"
        }
    }
}
