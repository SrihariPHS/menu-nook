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

    @Environment(\.accessibilityReduceTransparency) private var solid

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
            well(tint: taskTint) {
                if let item = pendingTask(in: plan) {
                    taskRow(item, open: plan?.todos.filter { !$0.isDone }.count ?? 1)
                } else {
                    noteRow
                }
            }
            well(tint: trayTint, recessed: state.trayDrop && state.acceptsDrop == true) {
                if let tray, let file = tray.selected {
                    fileRow(file, files: tray.files)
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

    private func well<Content: View>(tint: Color, recessed: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let opaque = solid || contrast == .increased
        return content()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background {
                if opaque {
                    shape.fill(Color(white: 0.14))
                } else if recessed {
                    shape.fill(.black.opacity(0.52))
                    shape.fill(.radialGradient(colors: [tint.opacity(0.1), .clear], center: .leading,
                                               startRadius: 0, endRadius: 130))
                } else {
                    Color.clear.glassEffect(.clear.tint(.black.opacity(0.28)), in: shape)
                        .background(Color(white: 0.075), in: shape)
                    shape.fill(.radialGradient(colors: [tint.opacity(0.12), .clear],
                                               center: UnitPoint(x: 0.06, y: 0.15), startRadius: 0, endRadius: 150))
                    shape.fill(.linearGradient(colors: [.white.opacity(0.075), .clear, .black.opacity(0.15)],
                                               startPoint: .top, endPoint: .bottom))
                }
            }
            .overlay {
                if recessed {
                    shape.strokeBorder(.white.opacity(opaque ? 0.48 : 0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .allowsHitTesting(false)
                } else {
                shape.strokeBorder(.linearGradient(colors: [.white.opacity(opaque ? 0.45 : 0.28),
                                                             .white.opacity(opaque ? 0.38 : 0.07),
                                                             .white.opacity(opaque ? 0.38 : 0.13)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                    .allowsHitTesting(false)
                }
            }
    }

    @ViewBuilder
    private func taskRow(_ item: PlanItem, open: Int) -> some View {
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
                rowLabel(open == 1 ? "1 open task" : "\(open) open tasks", detail: "Review in Today") {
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
            rowLabel(hasDraft ? "Resume note" : "New note", detail: hasDraft ? "Draft" : "Quick capture") {
                glyph("square.and.pencil", tint: taskTint)
            }
        }
        .accessibilityLabel(action)
        .help(action)
    }

    private func fileRow(_ file: URL, files: [URL]) -> some View {
        let count = files.count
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
                    let fan = [file] + Array(files.lazy.filter { $0 != file }.prefix(2))
                    ZStack {
                        ForEach(Array(fan.enumerated().reversed()), id: \.element) { index, url in
                            Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: url.pathExtension) ?? .data))
                                .resizable().scaledToFit()
                                .frame(width: 30, height: 34)
                                .rotationEffect(.degrees(index == 0 ? 0 : index == 1 ? -14 : 14))
                                .offset(x: index == 0 ? 0 : index == 1 ? -7 : 7)
                                .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
                        }
                    }
                    .frame(width: 42, height: 38)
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
            .font(.system(size: 21, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 38, height: 38)
            .shadow(color: tint.opacity(0.28), radius: 6, y: 2)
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
                RoundedRectangle(cornerRadius: 18)
                    .fill(.white.opacity(pressed ? 0.12 : hovered ? 0.065 : 0))
                    .padding(2)
            }
            .contentShape(.rect)
            .onHover { hovered = $0 }
    }
}
