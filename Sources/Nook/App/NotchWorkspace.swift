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
    private var isCurrent: Bool {
        !preview && state.open && state.expanded && state.page == .home &&
            state.entry == nil && state.acceptsDrop == nil
    }

    var body: some View {
        let model = preview ? nil : AppModel.shared
        let plan = model?.tool("plan") as? PlanTool
        let tray = model?.notch.tray.items

        HStack(spacing: 10) {
            well {
                if let item = pendingTask(in: plan) {
                    taskRow(item)
                } else {
                    noteRow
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
        .allowsHitTesting(isCurrent)
        .accessibilityHidden(!isCurrent)
    }

    private var currentNotch: NotchController? {
        guard isCurrent else { return nil }
        let controller = AppModel.shared.notch
        return state === controller.state ? controller : nil
    }

    private func pendingTask(in plan: PlanTool?) -> PlanItem? {
        plan?.upNext ?? plan?.todos.first { !$0.isDone }
    }

    private func well<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        return content()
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

    @ViewBuilder
    private func taskRow(_ item: PlanItem) -> some View {
        if titlesVisible {
            HStack(spacing: 0) {
                Button {
                    complete(item.id)
                } label: {
                    glyph("circle", tint: taskTint)
                        .padding(.leading, 10)
                        .padding(.trailing, 7)
                        .frame(maxHeight: .infinity)
                }
                .accessibilityLabel("Mark \(item.title) done")
                .help("Mark task done")
                .privacySensitive()
                .id(item.id)

                Button {
                    currentNotch?.select(.today)
                } label: {
                    HStack(spacing: 11) {
                        rowText(item.title, detail: "Next task", privateTitle: true)
                        arrow
                    }
                    .padding(.leading, 4)
                    .padding(.trailing, 18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .accessibilityLabel("Open Today, next task \(item.title)")
                .help("Open Today")
                .privacySensitive()
            }
        } else {
            Button {
                currentNotch?.select(.today)
            } label: {
                rowLabel("Open Today to review", detail: "Next task") {
                    glyph("checklist", tint: taskTint)
                }
            }
            .accessibilityLabel("Open Today to review tasks")
            .help("Open Today")
        }
    }

    private var noteRow: some View {
        let hasDraft = !state.draftNote.isEmpty
        let action = hasDraft ? "Resume note draft" : "New note"
        return Button {
            guard let notch = currentNotch,
                  let plan = AppModel.shared.tool("plan") as? PlanTool,
                  pendingTask(in: plan) == nil else { return }
            notch.activate("note")
        } label: {
            rowLabel(hasDraft ? "Note draft" : "New note", detail: "No open tasks") {
                glyph("square.and.pencil", tint: taskTint)
            }
        }
        .accessibilityLabel(action)
        .help(action)
    }

    private func fileRow(_ file: URL, count: Int) -> some View {
        let countText = count == 1 ? "1 parked file" : "\(count.formatted()) parked files"
        return Button {
            currentNotch?.select(.tray)
        } label: {
            if isPrivate {
                rowLabel("File tray", detail: countText) {
                    glyph("doc", tint: trayTint)
                }
            } else {
                rowLabel(file.lastPathComponent, detail: countText, privateTitle: true) {
                    Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: file.pathExtension) ?? .data))
                        .resizable().scaledToFit()
                        .frame(width: 27, height: 29)
                        .frame(width: 38, height: 38)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
                .onDrag {
                    guard !isPrivate, let notch = currentNotch,
                          notch.tray.items.selected == file else { return NSItemProvider() }
                    return NSItemProvider(object: file as NSURL)
                }
                .id(file)
            }
        }
        .accessibilityLabel(isPrivate ? "Open Tray, \(countText)" :
            "Open Tray, \(countText), selected file \(file.lastPathComponent)")
        .help(isPrivate ? "Open Tray" : "Open Tray or drag this file into another app")
        .privacySensitive(!isPrivate)
    }

    private var emptyTrayRow: some View {
        Button {
            currentNotch?.select(.tray)
        } label: {
            rowLabel(dropEnabled ? "Drop files here" : "Open Tray", detail: "File tray") {
                glyph(dropEnabled ? "tray.and.arrow.down" : "tray", tint: trayTint)
            }
        }
        .accessibilityLabel("Open Tray")
        .accessibilityHint(dropEnabled ? "Drop files to park them in Tray" : "Shows parked files")
        .help(dropEnabled ? "Drop files here or open Tray" : "Open Tray")
    }

    private func rowLabel<Icon: View>(_ title: String, detail: String, privateTitle: Bool = false,
                                      @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 11) {
            icon()
            rowText(title, detail: detail, privateTitle: privateTitle)
            arrow
        }
        .padding(.leading, 10)
        .padding(.trailing, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(.white.opacity(pressed ? 0.12 : hovered ? 0.065 : 0))
                    .padding(2)
            }
            .contentShape(.rect)
            .onHover { hovered = $0 }
    }
}
