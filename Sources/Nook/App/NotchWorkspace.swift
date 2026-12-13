import AppKit
import NookCore
import SwiftUI
import UniformTypeIdentifiers

/// The standard Home workspace, with quick actions for the next task and selected tray file.
struct NotchWorkspace: View {
    let state: NotchController.Presentation
    let preview: Bool

    @AppStorage(Pref.notchTaskTitle) private var showsTaskTitles = false
    @AppStorage("float.edgeDrop") private var dropEnabled = true
    @Environment(\.redactionReasons) private var redaction
    @Environment(\.colorSchemeContrast) private var contrast

    private let taskTint = NotchController.Page.today.tint
    private let trayTint = NotchController.Page.tray.tint
    private var isPrivate: Bool { redaction.contains(.privacy) }
    private var titlesVisible: Bool { showsTaskTitles && !isPrivate }

    var body: some View {
        let model = preview ? nil : AppModel.shared
        let plan = model?.tool("plan") as? PlanTool
        let tray = model?.notch.tray.items

        HStack(spacing: 10) {
            well {
                if let item = pendingTask(in: plan) {
                    taskRow(item)
                } else {
                    newTaskRow
                }
            }
            well {
                if let tray, let file = tray.selected {
                    fileRow(file, count: tray.files.count)
                } else {
                    emptyTrayRow
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .foregroundStyle(.white)
        .buttonStyle(WorkspaceButtonStyle())
        .allowsHitTesting(!preview)
        .accessibilityHidden(preview)
    }

    private var currentNotch: NotchController? {
        guard !preview, state.open, state.page == .home, state.entry == nil,
              state.acceptsDrop == nil else { return nil }
        let controller = AppModel.shared.notch
        return state === controller.state ? controller : nil
    }

    private func pendingTask(in plan: PlanTool?) -> PlanItem? {
        plan?.upNext ?? plan?.todos.first { !$0.isDone }
    }

    private func well<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        return content()
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background {
                shape.fill(.linearGradient(colors: [Color(white: 0.105), Color(white: 0.068)],
                                           startPoint: .top, endPoint: .bottom))
            }
            .overlay {
                shape.strokeBorder(.white.opacity(contrast == .increased ? 0.36 : 0.12), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }

    private func taskRow(_ item: PlanItem) -> some View {
        let title = titlesVisible ? item.title : "Open Today to review"
        return HStack(spacing: 7) {
            if titlesVisible {
                Button {
                    complete(item.id)
                } label: {
                    glyph("circle", tint: taskTint)
                }
                .accessibilityLabel("Mark \(title) done")
                .help("Mark task done")
                .privacySensitive()
            } else {
                glyph("checklist", tint: taskTint)
            }

            Button {
                currentNotch?.select(.today)
            } label: {
                HStack(spacing: 7) {
                    rowText(title, detail: "Next task", privateTitle: titlesVisible)
                    arrow
                }
                .padding(.horizontal, 4)
                .padding(.trailing, 4)
                .frame(minHeight: 44)
            }
            .accessibilityLabel(titlesVisible ? "Open Today, next task \(title)" : "Open Today to review tasks")
            .help("Open Today")
            .privacySensitive(titlesVisible)
        }
    }

    private var newTaskRow: some View {
        Button {
            guard let notch = currentNotch,
                  let plan = AppModel.shared.tool("plan") as? PlanTool,
                  pendingTask(in: plan) == nil else { return }
            notch.activate("task")
        } label: {
            HStack(spacing: 11) {
                glyph("plus", tint: taskTint)
                rowText("New task", detail: "No open tasks")
                arrow
            }
            .padding(.trailing, 8)
            .frame(minHeight: 44)
        }
        .accessibilityLabel("New task")
        .accessibilityHint("Opens the task composer")
        .help("New task  ⌘T")
    }

    private func fileRow(_ file: URL, count: Int) -> some View {
        let countText = count == 1 ? "1 parked file" : "\(count.formatted()) parked files"
        return HStack(spacing: 7) {
            if isPrivate {
                HStack(spacing: 11) {
                    glyph("doc", tint: trayTint)
                    rowText("File tray", detail: countText)
                }
            } else {
                HStack(spacing: 11) {
                    Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: file.pathExtension) ?? .data))
                        .resizable().scaledToFit()
                        .frame(width: 27, height: 29)
                        .frame(width: 38, height: 38)
                    rowText(file.lastPathComponent, detail: countText, privateTitle: true)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
                .onTapGesture { currentNotch?.select(.tray) }
                .accessibilityAction { currentNotch?.select(.tray) }
                .onDrag {
                    guard let notch = currentNotch, notch.tray.items.selected == file else { return NSItemProvider() }
                    return NSItemProvider(object: file as NSURL)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(countText), selected file \(file.lastPathComponent)")
                .help("Open Tray or drag this file into another app")
                .privacySensitive()
            }

            Button {
                currentNotch?.select(.tray)
            } label: {
                arrow.frame(width: 33, height: 44)
            }
            .accessibilityLabel("Open Tray")
            .help("Open Tray")
        }
    }

    private var emptyTrayRow: some View {
        Button {
            currentNotch?.select(.tray)
        } label: {
            HStack(spacing: 11) {
                glyph(dropEnabled ? "tray.and.arrow.down" : "tray", tint: trayTint)
                rowText(dropEnabled ? "Drop files here" : "Open Tray", detail: "File tray")
                arrow
            }
            .padding(.trailing, 8)
            .frame(minHeight: 44)
        }
        .accessibilityLabel("Open Tray")
        .accessibilityHint(dropEnabled ? "Drop files to park them in Tray" : "Shows parked files")
        .help(dropEnabled ? "Drop files here or open Tray" : "Open Tray")
    }

    private func rowText(_ title: String, detail: String, privateTitle: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(detail)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.69))
                .monospacedDigit()
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .truncationMode(.middle)
                .privacySensitive(privateTitle)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func glyph(_ name: String, tint: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 38, height: 38)
            .background(tint.opacity(0.1), in: .rect(cornerRadius: 10))
            .accessibilityHidden(true)
    }

    private var arrow: some View {
        Image(systemName: "chevron.forward")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white.opacity(0.63))
            .accessibilityHidden(true)
    }

    private func complete(_ id: UUID) {
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        guard currentNotch != nil, titlesVisible, Pref.bool(Pref.notchTaskTitle),
              let plan = AppModel.shared.tool("plan") as? PlanTool,
              pendingTask(in: plan)?.id == id, plan.item(id)?.isDone == false else { return }
        plan.toggleDone(id)
        AccessibilityNotification.Announcement("Task completed").post()
    }
}

private struct WorkspaceButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let keyboard = NSApp.currentEvent?.type == .keyDown
        let moves = !reduceMotion && Motion.moves && !keyboard
        return configuration.label
            .background(.white.opacity(pressed ? 0.12 : hovered ? 0.065 : 0), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
            .scaleEffect(pressed && moves ? 0.97 : 1)
            .animation(moves ? Motion.press : nil, value: pressed)
            .onHover { hovered = $0 }
    }
}
