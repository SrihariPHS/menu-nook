import AppKit
import NookCore
import SwiftUI

/// Flick, coming out of the notch. Off until you turn it on; Flick's own windows come back when you turn it off.
final class FlickTool: NookTool {
    let id = "flick", name = "Flick", symbol = "cursorarrow.rays"
    var showsTile: Bool { Pref.bool(Pref.flickShow) }
    private var link: FlickLink { .shared }

    func start() { link.start(); FlickDock.shared.start() }
    func click(from origin: NSRect?) { FlickPill.shared.open() }
    func settings() -> AnyView { AnyView(FlickSettings()) }

    func menu() -> NSMenu? {
        guard link.stage == .on else { return FlickLink.url == nil ? nil : NSMenu(items: [ClosureMenuItem("Open Flick", symbol: "power") { self.link.turnOn() }]) }
        let s = link.state
        var items: [NSMenuItem] = []
        if s.working { items.append(ClosureMenuItem("Stop", symbol: "stop.fill") { self.link.act("stop") }) }
        items.append(ClosureMenuItem(s.call ? "End the conversation" : "Talk to Flick", symbol: s.call ? "phone.down.fill" : "mic.fill") { self.link.act(s.call ? "hangup" : "talk") })
        items.append(ClosureMenuItem("Memory and activity…", symbol: "brain") { self.link.act("library") })
        items.append(.separator())
        items.append(ClosureMenuItem("Quit Flick", symbol: "power") { self.link.turnOff() })
        return NSMenu(items: items)
    }

    // Web pages can open nook:// links, so nothing here may send a request, use the microphone or answer for you.
    func cli(_ cmd: NookCommand) -> CLIResult {
        let words = cmd.args.joined(separator: " "), there = FlickLink.url != nil, on = FlickLink.running != nil
        switch cmd.action.lowercased() {
        case "", "status":
            if cmd.json { return .output("{\"installed\":\(there),\"running\":\(on),\"comesWithNook\":\(FlickLink.inside != nil),\"inNotch\":\(Pref.bool(Pref.flickShow)),\"unusedMinutes\":\(Pref.int(Pref.flickUnused, 0))}") }
            return .output(!there ? "Flick isn’t on this Mac." : (on ? "Flick is open" : "Flick is closed") + (Pref.bool(Pref.flickShow) ? ", and shows in the notch" : ", in its own window"))
        case "unused":
            guard let m = OnDemand.minutes(words) else { return .failure("Say how long: nook flick unused 1h, or never") }
            return .forward(m == 0 ? "Flick stays open until you quit it." : "Flick quits after \(Fmt.short(Double(m) * 60)) without use.")
        case "ask" where words.isEmpty: return .failure("Say what to ask: nook flick ask open my downloads")
        case "on", "ask", "open":
            guard there else { return .failure("Flick isn’t on this Mac. Get it at \(FlickLink.guide.absoluteString)") }
            return .forward(["on": "Opening Flick in the notch.", "ask": "It’s in Flick’s box. Press Return there to send it."][cmd.action.lowercased()] ?? "Opening Flick.")
        case "off": return .forward("Flick goes back to its own window.")
        case "quit": return .forward("Quitting Flick.")
        case "stop": return .forward("Stopping what Flick is doing.")
        default: return .failure("Usage: nook flick [status] [--json] | on | off | open | ask <words> | stop | quit | unused <1h|never>")
        }
    }
    func perform(_ cmd: NookCommand) {
        let words = cmd.args.joined(separator: " "), pill = FlickPill.shared
        switch cmd.action.lowercased() {
        case "on": Strip.set(id, true); link.turnOn(); pill.open()
        case "off": Strip.set(id, false)
        case "open", "": if Strip.isOn(id) { pill.open() }
        // From Flick itself, when it is opened with Nook connected: the one inside Nook takes over, or it is only saying it's there.
        case "handover": if Strip.isOn(id) { link.handover(); if words != "quiet" { pill.open() } }
        case "here": link.find()
        case "ask": if Strip.isOn(id), !words.isEmpty { link.text = String(words.prefix(2000)); pill.open() }
        case "stop": if link.state.working { link.act("stop") }
        case "quit": link.turnOff()
        case "unused": if let m = OnDemand.minutes(words) { UserDefaults.standard.set(m, forKey: Pref.flickUnused); link.doze() }
        default: break
        }
    }
    var cliUsage: [String] {
        ["nook flick [status] [--json]              Is Flick there, open, and shown in the notch",
         "nook flick on|off                        Show Flick in the notch, or leave it in its own window",
         "nook flick ask open my downloads         Put words in Flick’s box. You press Return to send them",
         "nook flick open|stop|quit                Type to it, stop the task, or quit it",
         "nook flick unused 1h                     Quit after this long without use: 1h, never"]
    }
}

private struct FlickSettings: View {
    private var link: FlickLink { .shared }
    @AppStorage(Pref.flickUnused) private var unused = 0
    @AppStorage(Pref.flickShow) private var shown = false

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    switch link.stage {
                    case .missing: Link("Get Flick", destination: FlickLink.guide)
                    case .on, .asking: Button("Quit Flick") { link.turnOff() }
                    case .opening where !link.settingUp: Button("Opening…") {}.disabled(true)
                    case .stuck: Button("Open it again") { link.restart() }
                    case .refused: Button("Ask again") { link.askAgain() }
                    default: if shown { Button(link.stage == .off ? "Open Flick" : "Try again") { link.turnOn() } }
                    }
                } label: { Text(shown ? FlickLink.title : "Flick uses its own window") }
                if FlickLink.inside != nil, FlickLink.running != nil, !FlickLink.usingInside {
                    LabeledContent { Button("Use the one in Nook") { link.useInside() } } label: { Text("This is the Flick you installed yourself"); Text("It updates by itself. The one in Nook is updated with Nook.").font(.system(size: 11.5)).foregroundStyle(.secondary) }
                }
                Note((FlickLink.usingInside ? "Flick comes with Nook and is updated with it. " : "") + "It works in your apps when you talk or type to it. Pull its pill down out of the notch and it has a window of its own; push it back up and it is here again.")
            }
            Section {
                // On a screen without a camera there is nothing to be left of.
                if NSScreen.screens.contains(where: { $0.nookConnection != nil }) { ChoicePicker("Comes out", key: Pref.flickPlace, FlickPlace.self) }
                Note("It is only as big as what it has to say, and goes back when it’s done.")
            }
            Section {
                Choose("Quit Flick when unused for", selection: $unused, options: OnDemand.choices.map { ($0.minutes, $0.label) }).onChange(of: unused) { link.doze() }
                Note("Flick’s own shortcuts, ⌘→ to type and ⌘. to talk, only work while it’s open. Waiting costs it almost nothing.")
            }
            if link.stage == .on {
                Section {
                    LabeledContent { Button("Open") { link.act("library") } } label: { Text("Flick’s own settings") }
                    Note("Its voice, its model, what it remembers and which apps it may use.")
                }
            }
        }
    }
}
