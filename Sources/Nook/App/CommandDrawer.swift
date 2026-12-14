import SwiftUI
import NookCore

/// The result list and the inspector share one selection for mouse and keyboard.
struct CommandDrawer: View {
    let state: NotchController.Presentation
    let sky: Sky
    let height: CGFloat
    @AppStorage(Pref.quickTools) private var arrangement = QuickLayout.defaults
    private var model: AppModel { .shared }
    private var notch: NotchController { model.notch }
    private var home: [String] { NotchController.homeTools(arrangement) }
    @Namespace private var selection

    var body: some View {
        let results = NotchController.directory(matching: state.search)
        let target = state.hovered ?? state.highlighted ?? results.first
        VStack(spacing: 7) {
            if state.search != nil {
                NotchToolSearch(state: state)
            } else {
                Button { notch.findTools() } label: {
                    HStack {
                        Label("Search tools or calculate", systemImage: "magnifyingglass")
                        Spacer()
                        Text("⌘F")
                    }.padding(.horizontal, 10).frame(height: 32)
                }.buttonStyle(SoftPress())
            }
            if let draft = state.draft {
                let title = switch draft {
                case .note: state.draftNote.isEmpty ? "Write note" : "Append to note draft"
                case .task: state.draftTask.isEmpty ? "Review task" : "Append to task draft"
                case .timer: "Review timer"
                }
                Button { notch.openDraft(draft) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(title).foregroundStyle(sky.light)
                            Text(draft.text).font(.title3).lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: "return")
                    }.padding(12).frame(maxHeight: .infinity)
                }.buttonStyle(SoftPress())
            } else if let answer = state.answer {
                Button { notch.copyAnswer() } label: {
                    HStack(spacing: 10) {
                        Text("=").foregroundStyle(sky.light)
                        Text(answer).monospacedDigit().lineLimit(1).minimumScaleFactor(0.52)
                        Spacer(minLength: 4)
                        let copied = state.copiedAnswer == answer
                        Label(copied ? "Copied" : "Copy  ↩", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(copied ? .mint : .white)
                    }
                    .font(.system(size: 24, weight: .medium, design: .rounded))
                    .padding(12).frame(maxHeight: .infinity)
                }.buttonStyle(SoftPress())
            } else if let target {
                GeometryReader { bounds in
                    HStack(spacing: 9) {
                        ScrollViewReader { reader in
                            ScrollView {
                                LazyVStack(spacing: 2) {
                                    ForEach(results, id: \.self) { id in
                                        row(id, selected: target == id).id(id)
                                    }
                                }
                            }
                            .scrollIndicators(.hidden)
                            .onChange(of: state.highlighted, initial: true) {
                                if let id = state.highlighted, state.hovered == nil { reader.scrollTo(id) }
                            }
                        }
                        if bounds.size.width >= 320 && bounds.size.height >= 91 {
                            inspector(target).frame(width: bounds.size.width * 0.46)
                        }
                    }
                }
            } else {
                VStack(spacing: 7) {
                    Text("No matching tools").font(.headline)
                    Text("Try “timer”, “note” or “5 km to mi”.").foregroundStyle(.secondary)
                }.frame(maxHeight: .infinity)
            }
        }
        .padding(.top, height > 130 ? 8 : 0)
        .animation(Motion.press, value: state.copiedAnswer)
    }

    private func row(_ id: String, selected: Bool) -> some View {
        let item = NotchController.tool(id)
        let destination = NotchController.destination(id)
        let setup = item?.showsTile == false
        return Button { notch.activate(id) } label: {
            HStack(spacing: 9) {
                Group {
                    if let item { item.glyph(size: 15) }
                    else { Image(systemName: destination?.icon ?? "folder") }
                }.foregroundStyle(item?.tint ?? sky.light).frame(width: 19)
                Text(NotchController.shortcutName(id)).lineLimit(1)
                Spacer(minLength: 1)
                if setup {
                    Text("Set up").font(.caption).foregroundStyle(.secondary)
                } else if selected {
                    Image(systemName: "return").font(.caption).foregroundStyle(sky.light)
                } else if home.contains(id) {
                    Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 9).frame(height: 31)
            .background {
                if selected {
                    let key = RoundedRectangle(cornerRadius: 10).fill(sky.light.opacity(0.17))
                    if Motion.moves { key.matchedGeometryEffect(id: "result", in: selection) } else { key }
                }
            }
        }
        .buttonStyle(PressableStyle())
        .onHover { inside in
            if inside {
                // Commit hover so the inspector stays put while crossing the gap to it.
                state.hovered = id
                withAnimation(Motion.press) { state.highlighted = id }
            } else if state.hovered == id { state.hovered = nil }
        }
        .contextMenu { actions(id) }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func hint(_ id: String) -> String {
        switch id {
        case "timer": "Try “timer 12m coffee”"
        case "task": "Try “task Call Sam at 4pm”"
        case "note": "Try “note New idea”"
        case "focus": "Drag the ruler to fine-tune a session."
        case "tray": "Park files to use in another app."
        case "today": "Browse your tasks and start one."
        case "media": "Switch playback sources."
        case "book": "Open your reading shelf."
        default: NotchController.tool(id)?.tileHint ?? "All your tools in a folder"
        }
    }

    private func inspector(_ id: String) -> some View {
        let item = NotchController.tool(id)
        let setup = item?.showsTile == false
        let name = NotchController.shortcutName(id)
        return VStack(alignment: .leading, spacing: 6) {
            if id == "book", let book = item as? BookTool, let record = book.state.current {
                HStack {
                    Text(record.title).lineLimit(1)
                    if book.swipesOnTile {
                        ForEach([-1, 1], id: \.self) { direction in
                            Button { book.step(direction) } label: {
                                Image(systemName: direction < 0 ? "chevron.left" : "chevron.right").frame(width: 20, height: 21)
                            }.buttonStyle(SoftPress()).accessibilityLabel(direction < 0 ? "Previous book" : "Next book")
                        }
                    }
                }
                ProgressView(value: min(1, max(0, record.progress))).tint(sky.light)
            } else {
                Text(name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
            }
            Text(setup ? "Enable in Settings" : hint(id))
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.72)).lineLimit(2)
            Spacer(minLength: 0)
            HStack {
                Button { notch.activate(id) } label: {
                    Text(setup ? "Set up" : "Open").fontWeight(.semibold).foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 26).background(sky.light, in: .capsule)
                }.buttonStyle(SoftPress(radius: 14))
                if !setup {
                    Menu { actions(id) } label: {
                        Image(systemName: "pin").frame(width: 26, height: 26)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Pin or configure " + name)
                }
            }
        }
        .padding(11).frame(maxHeight: .infinity, alignment: .leading)
        .background(.white.opacity(0.072), in: .rect(cornerRadius: 16))
        .id(id).transition(.opacity).animation(Motion.press, value: id)
    }

    @ViewBuilder private func actions(_ id: String) -> some View {
        if NotchController.shortcutIDs.contains(id) {
            Section(home.contains(id) ? "Move on Home" : "Pin to Home") {
                ForEach(Array(home.prefix(5).enumerated()), id: \.offset) { index, current in
                    Button("\(index + 1) · \(NotchController.shortcutName(current))") {
                        arrangement = QuickLayout.replacing(arrangement, available: NotchController.shortcutIDs, at: index, with: id)
                        notch.select(.home)
                        state.highlighted = id
                    }.disabled(current == id)
                }
            }
        }
        Button("Shortcut settings…") { notch.hide(); model.settings.show("notch") }
        if let tool = NotchController.tool(id), !id.hasPrefix("app.") {
            Button("\(tool.name) Settings…") { notch.hide(); model.settings.show(id) }
        }
    }
}
