import AppKit
import NookCore
import SwiftUI

/// Something that needs a minute before it is any use.
enum Tip: String, CaseIterable, Identifiable {
    case mail, calendar, people, book, paste, words, weather, phone
    var id: String { rawValue }

    var title: String {
        switch self {
        case .mail: "See new mail"
        case .calendar: "See your day"
        case .people: "Message people"
        case .book: "Add a book"
        case .paste: "Paste for you"
        case .words: "Copy words you see"
        case .weather: "Weather for your city"
        case .phone: "Copy on one, paste on the other"
        }
    }
    /// Said in the welcome, where there is little room.
    var detail: String {
        switch self {
        case .mail: "The newest from Mail, without opening it"
        case .calendar: "Today’s events beside your to-dos"
        case .people: "In WhatsApp, Messages and other apps"
        case .book: "Any PDF. It opens where you stopped"
        case .paste: "And hide menu bar icons, if you like"
        case .words: "From a picture, a video or any window"
        case .weather: "On Home, only checked when you open it"
        case .phone: "Between this Mac and your other devices"
        }
    }
    /// Said when it comes up by itself, days later.
    var why: String {
        switch self {
        case .mail: "Nook can show what’s new in Mail. macOS will ask you to allow it once."
        case .calendar: "Nook can show today’s events beside your to-dos. macOS will ask you to allow it once."
        case .people: "Add the people you write to most, and a message is ready in two presses."
        case .book: "Choose any PDF and Nook opens it at the page you stopped on, every time."
        case .paste: "Choose something you copied and Nook types it into the app you’re in. Drag Nook’s icon into one list in System Settings to allow it."
        case .words: "Drag over a picture or a video and its words are copied. macOS will ask you to allow it once."
        case .weather: "Choose your city and the week’s weather is on Home."
        case .phone: "Copy on this Mac and paste on your phone or another computer. Files in the tray can go along too."
        }
    }
    var action: String {
        switch self {
        case .mail, .calendar, .paste, .words: "Allow"
        case .people: "Add"
        case .book: "Choose"
        case .weather: "Choose city"
        case .phone: "Connect"
        }
    }
    var symbol: String {
        switch self {
        case .mail: "envelope.fill"
        case .calendar: "calendar"
        case .people: "bubble.left.and.bubble.right.fill"
        case .book: "book.closed.fill"
        case .paste: "document.on.clipboard"
        case .words: "text.viewfinder"
        case .weather: "cloud.sun.fill"
        case .phone: "doc.on.clipboard"
        }
    }
    private var app: String? { switch self { case .mail: MailBox.bundle; case .calendar: "com.apple.iCal"; default: nil } }
    var icon: NSImage? { app.flatMap(AppArt.icon) }

    /// Its tool is on, and this Mac has what it needs.
    var possible: Bool {
        switch self {
        case .mail, .people: Strip.isOn("inbox")
        #if PORT
        case .calendar: false
        #else
        case .calendar: Strip.isOn("plan")
        #endif
        case .book: Strip.isOn("book")
        case .paste, .words: Strip.isOn("clipboard")
        case .phone: ConnectedApp.clipsync.here
        case .weather: true
        }
    }
    var done: Bool {
        switch self {
        case .mail: Pref.bool(Pref.inboxAllowed)
        case .calendar: Pref.bool(Pref.planAgenda) || Pref.bool(Pref.planCalendar)
        case .people: !Chats.shared.people.isEmpty
        case .book: (AppModel.shared.tool("book") as? BookTool).map { !$0.state.records.isEmpty } ?? true
        case .paste: Allow.access.given
        case .words: Allow.screen.given
        case .weather: Pref.bool(Pref.weather)
        case .phone: ConnectedApp.clipsync.connected
        }
    }

    func act() {
        let notch = AppModel.shared.notch
        switch self {
        case .mail:
            UserDefaults.standard.set("mail", forKey: Pref.inboxTab)
            MailBox.shared.load(.all, asked: true)
            if !notch.state.touring { notch.select("inbox") }
        case .calendar:
            UserDefaults.standard.set(true, forKey: Pref.planAgenda)
            if !notch.state.touring { notch.select("plan") }
        case .people: UserDefaults.standard.set("chats", forKey: Pref.inboxTab); notch.select("inbox")
        case .book: (AppModel.shared.tool("book") as? BookTool)?.chooseFile()
        case .paste: Allow.ask(.access)
        case .words: Pref.bool(Pref.screenAsked) ? Allow.ask(.screen) : ScreenPick.allow()
        case .weather: notch.select("sky")
        case .phone: AppModel.shared.settings.show("clipsync")
        }
    }
}

struct TipMark: View {
    let tip: Tip, size: CGFloat
    var body: some View {
        if let icon = tip.icon { ArtIcon(image: icon, size: size) } else { Glyph(tip.symbol).font(.system(size: size * 0.66, weight: .medium)) }
    }
}

/// For the first few days, one reminder at a time about what isn't set up. It comes down from the
/// camera without taking the keyboard, leaves by itself, and never repeats one you answered.
@Observable
final class Tips {
    static let shared = Tips()
    private(set) var now: Tip?
    @ObservationIgnored private var timer: DispatchSourceTimer?
    private var d: UserDefaults { .standard }
    private var answered: [String] { Arrange.list(Pref.string(Pref.tipsSeen)) }
    /// What is left to say, starting after the last one: ignored, it has its turn again once the others have.
    private var left: [Tip] {
        let all = Tip.allCases, from = Tip(rawValue: Pref.string(Pref.tipsLast)).flatMap(all.firstIndex).map { $0 + 1 } ?? 0
        return (all[from...] + all[..<from]).filter { $0.possible && !$0.done && !answered.contains($0.rawValue) }
    }
    /// When the next one is due.
    var due: Date? { let t = Pref.double(Pref.tipsNext); return t > 0 ? Date(timeIntervalSince1970: t) : nil }

    /// The welcome is over: the first one is a couple of hours away.
    func begin() {
        guard Pref.bool(Pref.tips) else { return }
        d.set(0, forKey: Pref.tipsShown)
        d.set("", forKey: Pref.tipsSeen)
        d.set("", forKey: Pref.tipsLast)
        plan()
    }
    /// Carries on after Nook is opened again.
    func start() { if due != nil { arm() } }

    private func plan() {
        let next = Pref.bool(Pref.tips) && !left.isEmpty ? FirstDays.next(shown: Pref.int(Pref.tipsShown, 0), from: .now) : nil
        d.set(next?.timeIntervalSince1970 ?? 0, forKey: Pref.tipsNext)
        arm()
    }
    private func arm() {
        timer?.cancel()
        timer = nil
        guard let due else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + max(5, due.timeIntervalSinceNow), leeway: .seconds(60))
        t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.come() } }
        t.resume()
        timer = t
    }
    private func come() {
        let notch = AppModel.shared.notch
        guard Pref.bool(Pref.tips), !left.isEmpty else { return plan() }
        // You're in the middle of something, or away from the Mac: later will do.
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard !notch.state.open, idle < 120 else { d.set(Date.now.addingTimeInterval(900).timeIntervalSince1970, forKey: Pref.tipsNext); return arm() }
        show()
    }
    /// Shows the next one. `nook tips now` comes here too.
    func show() {
        guard let tip = left.first else { return }
        now = tip
        d.set(tip.rawValue, forKey: Pref.tipsLast)
        d.set(Pref.int(Pref.tipsShown, 0) + 1, forKey: Pref.tipsShown)
        AppModel.shared.notch.showWhisper("tip", stays: false)
        plan()
    }
    /// For pictures of the page.
    func preview(_ tip: Tip) { now = tip }
    func answer(_ tip: Tip, yes: Bool) {
        d.set((answered + [tip.rawValue]).joined(separator: ","), forKey: Pref.tipsSeen)
        AppModel.shared.notch.hide()
        if yes { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { tip.act() } }
        plan()
    }
    func stop() {
        d.set(false, forKey: Pref.tips)
        plan()
        AppModel.shared.notch.hide()
    }

    func perform(_ cmd: NookCommand) {
        switch cmd.action {
        case "off": stop()
        case "on": d.set(true, forKey: Pref.tips); begin()
        default: show()
        }
    }
}

struct TipPage: View {
    var body: some View {
        if let tip = Tips.shared.now {
            HStack(alignment: .top, spacing: 16) {
                TipMark(tip: tip, size: 44).frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tip.title).font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text(tip.why).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.82)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        HoodButton(title: tip.action, symbol: "checkmark", filled: true, label: true) { Tips.shared.answer(tip, yes: true) }
                        HoodButton(title: "No thanks", symbol: "xmark", label: true) { Tips.shared.answer(tip, yes: false) }
                        Spacer(minLength: 0)
                        Button("Stop these reminders") { Tips.shared.stop() }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                    }
                    .padding(.top, 10)
                }
            }
            .frame(width: 440)
        }
    }
}
