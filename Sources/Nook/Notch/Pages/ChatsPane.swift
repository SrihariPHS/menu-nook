import AppKit
import NookCore
import SwiftUI
import UniformTypeIdentifiers

/// Your people across the top, then whoever you're writing to, or what's new.
struct ChatsPane: View {
    private var chats: Chats { .shared }
    private var history: ChatHistory { .shared }
    /// The form for a new person, or one being changed.
    @State private var form: Form?
    @AppStorage(Pref.chatHistory) private var reads = false
    @AppStorage(Pref.feedSites) private var saved = ""

    struct Form: Equatable { var id: UUID?; var name = "", handle = "", service = MessageService.messages }

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 12) {
                PeopleStrip(adding: form != nil && form?.id == nil, add: { withAnimation(Motion.page) { form = form == nil ? Form() : nil; chats.current = nil } },
                            edit: { p in withAnimation(Motion.page) { form = Form(id: p.id, name: p.name, handle: p.handle, service: p.service) } },
                            choose: { id in withAnimation(Motion.page) { form = nil; chats.choose(chats.current == id ? nil : id) } })
                Group {
                    if let form { PersonForm(form: form) { withAnimation(Motion.page) { self.form = nil } }.id(form.id).transition(.blurFade) }
                    else if let person = chats.writing { Composer(person: person).id(person.id).transition(.blurFade) }
                    else { recent.transition(.blurFade) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .well(radius: 20)
            }
            let places = Self.places(saved)
            Group {
                // Up to five share the height, as in Mail; more than that scroll.
                if places.count > 5 {
                    ScrollView { VStack(spacing: 8) { ForEach(places) { tile($0).frame(height: 50.8) } } }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
                } else { VStack(spacing: 8) { ForEach(places) { tile($0).frame(maxHeight: 64) }; Spacer(minLength: 0) } }
            }
            .frame(width: 154)
        }
        .frame(height: 286)
        .animation(Motion.page, value: chats.current)
        .onAppear { history.watch(true) }
        .onDisappear { history.watch(false); chats.tidy() }
        .onChange(of: reads) { history.settingChanged() }
    }

    // MARK: What's new

    @ViewBuilder private var recent: some View {
        if let held = chats.holding {
            let what = held.files.isEmpty ? "“" + held.text.prefix(60) + (held.text.count > 60 ? "…”" : "”") : held.files.count == 1 ? held.files[0].lastPathComponent : "\(held.files.count) files"
            invitation(chats.favourites.isEmpty ? "Add the person it’s for" : "Who is it for?", what.replacingOccurrences(of: "\n", with: " ") + "\nNothing is sent until you send it.", "Cancel", symbol: "xmark") { chats.letGo() }
        } else if reads, !history.rows.isEmpty {
            ScrollView { VStack(spacing: 2) { ForEach(history.rows) { ChatRow(chat: $0) } }.padding(6) }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never).rounded(20)
        } else if reads, history.locked {
            invitation("Allow Nook to see your messages", "Nook gives you its icon to drag into System Settings. macOS opens Nook again after that.", "Open System Settings") { ChatHistory.openAccess() }
        } else if reads {
            invitation(history.loaded ? "No conversations yet" : "Getting your messages…", nil, nil) {}
        } else if chats.favourites.isEmpty {
            invitation("Add someone you write to often", "Click them to write. Nook keeps what you typed until you send it.", "Add a person", symbol: "plus") { withAnimation(Motion.page) { form = Form() } }
        } else {
            invitation("Choose someone to write to", "To also see your newest messages here, let Nook read them. They stay on this Mac.", "Show my messages") { reads = true; history.askForNames() }
        }
    }

    private func invitation(_ title: String, _ detail: String?, _ button: String?, symbol: String = "arrow.right", _ action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 14.5, weight: .semibold))
            if let detail { Text(detail).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.78)).multilineTextAlignment(.center).frame(width: 330) }
            if let button { HoodButton(title: button, symbol: symbol, label: true, action: action).padding(.top, 2) }
        }
    }

    // MARK: Apps and sites

    struct Place: Identifiable { let id: String, name: String, bundle: String?, site: FeedSite? }
    /// Apps you have first. A site stands in only where there is no app for it.
    static func places(_ saved: String) -> [Place] {
        let twins: [FeedSite: [String]] = [.whatsapp: ["net.whatsapp.WhatsApp"], .telegram: ["ru.keepcoder.Telegram", "org.telegram.desktop"], .discord: ["com.hnc.Discord"], .messenger: ["com.facebook.archon"]]
        let apps = Badges.chat.filter { !["com.apple.FaceTime", "com.apple.mobilephone"].contains($0) || Badges.shared.apps[$0] != nil }
            .compactMap { id in NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { Place(id: id, name: FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "").replacingOccurrences(of: "Microsoft ", with: ""), bundle: id, site: nil) } }
        let have = Set(apps.map(\.id)), mine = FeedsTool.sites(saved)
        let sites = [FeedSite.whatsapp, .instagram, .messenger, .telegram, .discord, .snapchat].filter { site in
            !(twins[site] ?? []).contains(where: have.contains) && (mine.contains(site) || site == .instagram || Chats.shared.people.contains { $0.service.site == site })
        }
        return apps + sites.map { Place(id: $0.rawValue, name: $0.name, bundle: nil, site: $0) }
    }

    @ViewBuilder private func tile(_ place: Place) -> some View {
        if let bundle = place.bundle {
            PlaceTile(title: place.name, count: Badges.shared.apps[bundle]) { if let icon = AppArt.icon(bundle) { ArtIcon(image: icon, size: 24) } } action: {
                guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
                AppModel.shared.notch.hide()
                NSWorkspace.shared.openApplication(at: app, configuration: .init())
            }
        } else if let site = place.site {
            let seen = Badges.shared.sites[site]
            PlaceTile(title: place.name, count: seen?.count, help: seen.map { "\($0.count) unread when you last looked, at \(Fmt.time($0.at))" } ?? "Open \(place.name)") { SiteMark(site: site, size: 18) } action: { FeedsTool.open(site) }
        }
    }
}

// MARK: - People

private struct PeopleStrip: View {
    let adding: Bool
    let add: () -> Void, edit: (Person) -> Void, choose: (UUID) -> Void
    private var chats: Chats { .shared }
    @State private var board = Arranging()

    var body: some View {
        let people = chats.favourites
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(people) { p in
                    PersonFace(person: p, on: chats.current == p.id)
                        .modifier(Arrangeable(id: p.id.uuidString, removable: false))
                        .contextMenu {
                            Button("Write to \(p.name)") { if chats.current != p.id { choose(p.id) } }
                            Button("Open the chat in \(Chats.place(p))") { chats.openChat(p.id) }
                            Button("Remind me to reply…") { Remind.about(Remind.reply(p)) }
                            Divider()
                            Button("Change…") { edit(p) }
                            Button("Remove", role: .destructive) { chats.remove(p.id) }
                        }
                        .transition(.blurFade)
                }
                Press(action: add) {
                    VStack(spacing: 5) {
                        Image(systemName: "plus").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).background(.white.opacity(adding ? 0.24 : 0.12), in: .circle)
                        Text("Add").font(.system(size: 11, weight: .semibold))
                    }
                    .frame(width: 66).contentShape(.rect)
                }
                .buttonStyle(SoftPress(scale: 0.9)).accessibilityLabel("Add a person")
            }
            .arranges(board, moved: { id, at in
                guard let id = UUID(uuidString: id) else { return }
                let others = people.filter { $0.id != id }
                chats.move(id, to: Arrange.slot(at, in: others.compactMap { board.frame($0.id.uuidString) }))
            }) { id in if let p = people.first(where: { $0.id.uuidString == id }) { PersonFace(person: p, on: false) } }
        }
        .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
        .frame(height: 68)
        .onAppear {
            board.tap = { id in if let id = UUID(uuidString: id) { choose(id) } }
            board.name = { id in people.first { $0.id.uuidString == id }?.name ?? "" }
            board.nudge = { id, by in if let id = UUID(uuidString: id), let i = chats.favourites.firstIndex(where: { $0.id == id }) { chats.move(id, to: i + by) } }
        }
    }
}

private struct PersonFace: View {
    let person: Person, on: Bool
    @State private var over = false
    var body: some View {
        VStack(spacing: 5) {
            Face(name: person.name, size: 44)
                .overlay(alignment: .bottomTrailing) { ServiceMark(person: person, size: 18).offset(x: 4, y: 3) }
                .overlay(alignment: .topTrailing) { if person.hasDraft { Image(systemName: "pencil").font(.system(size: 8.5, weight: .heavy)).foregroundStyle(.black).frame(width: 16, height: 16).background(.white, in: .circle).offset(x: 3, y: -2).transition(.blurFade) } }
            Text(person.name).font(.system(size: 11, weight: .semibold)).lineLimit(1).frame(width: 62)
        }
        .frame(width: 66).padding(.vertical, 4)
        .background(.white.opacity(on ? 0.18 : over ? 0.1 : 0), in: .rect(cornerRadius: 16, style: .continuous))
        .contentShape(.rect)
        .notchHover { over = $0 }
        .animation(Motion.hover, value: over)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(person.name), \(Chats.place(person))\(person.hasDraft ? ", unfinished message" : "")")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .help(person.hasDraft ? "Unfinished message to \(person.name)" : "Write to \(person.name)")
    }
}

/// The app's own icon, or the site's mark where there is no app.
struct ServiceMark: View {
    let person: Person, size: CGFloat
    var body: some View {
        // A browser's icon wouldn't say email, so Gmail and the like get an envelope.
        if person.service == .email, AppArt.mailer == AppArt.browser { Image(systemName: "envelope.fill").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.black).frame(width: size, height: size).background(.white, in: .rect(cornerRadius: size * 0.28, style: .continuous)) }
        else if person.service == .email, let app = AppArt.mailer { ArtIcon(image: NSWorkspace.shared.icon(forFile: app.path), size: size) }
        else if let icon = person.service.apps.lazy.compactMap(AppArt.icon).first { ArtIcon(image: icon, size: size) }
        else if let site = person.service.site ?? URL(string: person.handle).flatMap(FeedSite.match) {
            SiteMark(site: site, size: size * 0.6).foregroundStyle(.black).frame(width: size, height: size).background(.white, in: .rect(cornerRadius: size * 0.28, style: .continuous))
        } else { Image(systemName: "link").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.black).frame(width: size, height: size).background(.white, in: .rect(cornerRadius: size * 0.28, style: .continuous)) }
    }
}

// MARK: - Writing

private struct Composer: View {
    let person: Person
    private var chats: Chats { .shared }
    @FocusState private var focused: Bool

    var body: some View {
        let last = person.chat.flatMap { id in ChatHistory.shared.rows.first { $0.id == id } }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ServiceMark(person: person, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(person.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(last.map { ($0.mine ? "You: " : "") + $0.last } ?? Chats.place(person)).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.78)).lineLimit(last == nil ? 1 : 2)
                }
                .privacySensitive()
                Spacer(minLength: 4)
                if !person.kept { HoodButton(title: "Keep as a favourite", symbol: "star") { chats.keep(person.id) } }
                HoodButton(title: "Open the chat in \(Chats.place(person))", symbol: "arrow.up.right") { chats.openChat(person.id) }
                HoodButton(title: "Close. What you typed is kept", symbol: "xmark") { withAnimation(Motion.page) { chats.current = nil }; chats.tidy() }
            }
            TextField("Message \(person.name)", text: Binding(get: { person.draft }, set: { new in chats.edit(person.id) { $0.draft = new }; chats.problem = nil }), axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 14, weight: .medium)).lineLimit(1...4).focused($focused)
                .onKeyPress(keys: [.return], phases: .down) { press in
                    if press.modifiers.contains(.shift) || press.modifiers.contains(.option) { return .ignored }
                    if person.hasDraft { chats.send(person.id) }
                    return .handled
                }
                .padding(.horizontal, 13).padding(.vertical, 9).frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                .background(.white.opacity(focused ? 0.14 : 0.09), in: .rect(cornerRadius: 18, style: .continuous))
                .privacySensitive()
            if !person.files.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) { ForEach(person.files, id: \.self) { file($0) } }
                }
                .scrollIndicators(.never).frame(height: 30)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                HoodButton(title: "Add a file", symbol: "paperclip", action: attach)
                Text(chats.problem ?? Chats.note(person) ?? (person.handed == nil || person.hasDraft ? "" : "Didn’t go? Put it back."))
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(chats.problem == nil ? .white.opacity(0.78) : .orange).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                Spacer(minLength: 4)
                if person.handed != nil, person.draft.isEmpty { HoodButton(title: "Put back", symbol: "arrow.uturn.backward", label: true) { chats.putBack(person.id); focused = true } }
                HoodButton(title: chats.sending ? "Sending…" : Chats.verb(person), symbol: person.hasDraft ? "paperplane.fill" : "arrow.up.right", filled: true, label: true) { person.hasDraft ? chats.send(person.id) : chats.openChat(person.id) }
                    .disabled(chats.sending).opacity(chats.sending ? 0.6 : 1)
            }
        }
        .padding(13)
        .animation(Motion.page, value: person.files)
        .animation(Motion.page, value: person.hasDraft)
        .modifier(Types(focus: $focused, draft: { person.draft }))
        // Taking focus selects what's there, and the next key would wipe the draft.
        .onChange(of: focused) { _, on in if on { NotchController.caretToEnd(of: person.draft); DispatchQueue.main.async { NotchController.caretToEnd(of: person.draft) } } }
        .contextMenu {
#if !PORT
            if person.service == .messages {
                Toggle("Send without opening Messages", isOn: Binding(get: { Pref.bool(Pref.chatDirect) }, set: { UserDefaults.standard.set($0, forKey: Pref.chatDirect) }))
            }
#endif
            Button("Remind me to reply…") { Remind.about(Remind.reply(person)) }
            Button("Clear what I typed") { chats.edit(person.id) { ($0.draft, $0.files) = ("", []) } }
        }
    }

    private func file(_ path: String) -> some View {
        HStack(spacing: 6) {
            FileThumb(file: URL(fileURLWithPath: path), side: 20)
            Text((path as NSString).lastPathComponent).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 150)
            Press { chats.edit(person.id) { $0.files.removeAll { $0 == path } } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).frame(width: 18, height: 18).contentShape(.circle) }
                .buttonStyle(SoftPress(scale: 0.8)).accessibilityLabel("Remove the file")
        }
        .padding(.leading, 5).padding(.trailing, 4).frame(height: 28).background(.white.opacity(0.12), in: .capsule)
    }

    private func attach() {
        let picker = NSOpenPanel(), id = person.id
        picker.allowsMultipleSelection = true
        picker.prompt = "Add"
        NSApp.activate()
        picker.begin { if $0 == .OK { Chats.shared.write(to: id, files: picker.urls) } }
    }
}

private struct ChatRow: View {
    let chat: Conversation
    @State private var over = false
    var body: some View {
        Press { let id = Chats.shared.person(for: chat); withAnimation(Motion.page) { Chats.shared.choose(id) } } label: {
            HStack(spacing: 10) {
                Face(name: chat.name, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(chat.name).font(.system(size: 12.5, weight: chat.unread > 0 ? .bold : .medium))
                        Spacer(minLength: 4)
                        Text(Calendar.current.isDateInToday(chat.at) ? Fmt.time(chat.at) : chat.at.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.6)).fixedSize()
                    }
                    Text((chat.mine ? "You: " : "") + chat.last.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 11.5)).foregroundStyle(.white.opacity(chat.unread > 0 ? 0.9 : 0.68))
                }
                .lineLimit(1)
                if chat.unread > 0 { CountPill(count: chat.unread) }
            }
            .padding(.horizontal, 8).frame(height: 44)
            .background(.white.opacity(over ? 0.1 : 0), in: .rect(cornerRadius: 14, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(SoftPress(scale: 0.98))
        .notchHover { over = $0 }
        .animation(Motion.hover, value: over)
        .contextMenu {
            Button("Reply") { Chats.shared.current = Chats.shared.person(for: chat) }
            if chat.members.count == 1 { Button("Keep as a favourite") { Chats.shared.keep(Chats.shared.person(for: chat)) } }
            Button("Remind me to reply…") { let id = Chats.shared.person(for: chat); if let p = Chats.shared.person(id) { Remind.about(Remind.reply(p)) } }
            Button("Copy the message") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(chat.last, forType: .string) }
        }
        .privacySensitive()
    }
}

// MARK: - Adding someone

private struct PersonForm: View {
    @State var form: ChatsPane.Form
    let done: () -> Void
    @State private var problem: String?
    @FocusState private var field: Int?

    private static let choices = MessageService.allCases.filter { $0.apps.isEmpty || $0 == .email || $0.site != nil || $0.apps.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Wrap(gap: 6) {
                ForEach(Self.choices, id: \.self) { service in
                    let on = form.service == service
                    Press { withAnimation(Motion.hover) { form.service = service; problem = nil } } label: {
                        HStack(spacing: 6) {
                            ServiceMark(person: Person(name: "", service: service, handle: ""), size: 17)
                            Text(service.name).font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(on ? .black : .white)
                        .padding(.leading, 7).padding(.trailing, 11).frame(height: 30).background(.white.opacity(on ? 0.92 : 0.12), in: .capsule)
                    }
                    .buttonStyle(SoftPress(scale: 0.94)).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack(spacing: 8) {
                input("Name", $form.name, 0)
                if [.messages, .whatsapp, .telegram, .teams, .email].contains(form.service) {
                    HoodButton(title: "Contacts", symbol: "person.crop.circle", label: true) {
                        ContactPick.shared.show(for: form.service) { name, handle in (form.name, form.handle, problem) = (form.name.isEmpty ? name : form.name, handle, nil) }
                    }
                    .help("Choose a number from Contacts. Nook only gets the one you pick.")
                }
            }
            input(form.service.asks, $form.handle, 1)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if let problem { Text(problem).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.orange).lineLimit(2) }
                Spacer(minLength: 0)
                HoodButton(title: "Cancel", symbol: "xmark", label: true, action: done)
                HoodButton(title: form.id == nil ? "Add" : "Save", symbol: "checkmark", filled: true, label: true, action: save)
            }
        }
        .padding(13)
        .onAppear { field = 0 }
    }

    private func input(_ prompt: String, _ text: Binding<String>, _ i: Int) -> some View {
        TextField(prompt, text: text).textFieldStyle(.plain).font(.system(size: 13.5, weight: .medium)).focused($field, equals: i)
            .onSubmit { if i == 0 { field = 1 } else { save() } }
            .padding(.horizontal, 13).frame(height: 34).background(.white.opacity(field == i ? 0.14 : 0.09), in: .capsule)
    }
    private func save() {
        problem = Chats.shared.add(form.name, form.service, form.handle, editing: form.id)
        if problem == nil { done() }
    }
}
