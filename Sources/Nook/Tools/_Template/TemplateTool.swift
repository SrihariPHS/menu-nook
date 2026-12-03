import NookCore
import SwiftUI

// Copy this folder to Tools/<Name>/, rename the type and `id`, then add it to
// `Registry.makeTools()`. That's all: it appears in the folder, Settings, the right-click
// menu and `nook help`. See AGENTS.md for the rules (battery, motion, settings).
//
// This example is a counter: `nook template` reads it, `nook template add 3` changes it.

@Observable
final class TemplateTool: NookTool {
    let id = "template"
    let name = "Template"
    let symbol = "square.dashed"
    var hasPanel: Bool { true }
    var badge: String? { count == 0 ? nil : "\(count)" }

    private(set) var count = 0
    @ObservationIgnored private let store = JSONStore<Int>.appSupport("template")

    /// Load state. Schedule nothing that wakes the CPU while idle.
    func start() { count = store.load().value ?? 0 }

    func add(_ n: Int) {
        count += n
        try? store.save(count)
    }

    func panel() -> AnyView {
        AnyView(HStack {
            Text("\(count)").font(.title.monospacedDigit()).contentTransition(.numericText())
            Spacer()
            Button("Add one") { withAnimation(Motion.tick) { self.add(1) } }.buttonStyle(.glass)
        }.padding(14))
    }

    func settings() -> AnyView {
        AnyView(Form { Note("Settings for this tool go here. Use @AppStorage with keys in Pref.") })
    }

    /// Runs inside the app (from `nook://template/<action>`).
    func perform(_ cmd: NookCommand) {
        if cmd.action == "add" { add(cmd.args.first.flatMap(Int.init) ?? 1) }
    }

    /// Runs in the short-lived CLI process: answer reads from the state file; validate writes, then forward.
    func cli(_ cmd: NookCommand) -> CLIResult {
        switch cmd.action {
        case "": .output(cmd.json ? "{\"count\": \(store.load().value ?? 0)}" : "\(store.load().value ?? 0)")
        case "add": .forward("Added")
        default: .failure("Usage: nook template [add <n>]")
        }
    }

    var cliUsage: [String] { ["nook template [add <n>]                   example tool"] }
}
