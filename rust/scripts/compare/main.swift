// The Swift half of scripts/compare-core.sh: writes the state files Rust has to read, and answers the same questions.
// Built from Sources/NookCore as it is, so it always speaks for the app itself.
import CoreGraphics
import Foundation
import NookCore

let words = CommandLine.arguments
// A moment to write the files at can be given; the questions always have the same one.
let now = Date(timeIntervalSince1970: words.count > 3 ? Double(words[3])! : 1_796_306_400.125)
let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Australia/Sydney")!; return c }()

func save<T: Codable>(_ name: String, _ value: T) {
    try! JSONStore<T>(url: URL(fileURLWithPath: words[2]).appendingPathComponent(name + ".json")).save(value)
}

func fixtures() {
    var study = NookTimer(name: "Chemistry", duration: 1500, start: now); study.study = StudyPlan(focus: 1500, rest: 300, rounds: 4)
    var paused = NookTimer(name: "Tea / “hot”\n\tnow", duration: 90.5, start: now + 0.0625); paused.pause(at: now + 10.75)
    var owned = NookTimer(name: "", duration: 3600, start: now, repeatEvery: 3600); owned.owner = "speak"; owned.link = UUID()
    let daily = NookTimer(name: "stand-up 👋", endingAt: now + 5000, now: now, daily: ClockTime(hour: 9, minute: 5))
    save("timer", [study, paused, owned, daily])
    save("timer-empty", [NookTimer]())
    var log = StudyLog(); log.add(1500, of: "Maths", at: now); log.add(612.4, of: "", at: now)
    save("study", log)

    var a = PlanItem(kind: .todo, title: "Call mum", remindAt: now + 3600.001, now: now)
    a.steps = [PlanStep(text: "Find number"), PlanStep(text: "Ring", done: true)]; a.body = "She’s home / after 5\n\u{7}\u{1F}\u{7F}é"
    a.about = PlanAbout(title: "Essay", url: "https://a.b/c?d=e", bundle: "com.apple.Safari", app: "Safari"); a.whenApp = "com.apple.Safari"
    a.reminderID = "R1"; a.eventID = "E1"; a.notified = now + 3600.001
    var b = PlanItem(kind: .note, title: "Verbs", now: now - 86_400.5); b.pinned = true; b.startRemembering(now: now, calendar: cal)
    var c = PlanItem(kind: .todo, title: "Done", now: now); c.toggleDone(now: now + 0.9996)
    save("plan", PlanState(items: [a, b, c]))
    save("plan-empty", PlanState())

    var clips = ClipHistory()
    clips.add(Clip(text: "https://x.com/a?b=c\\d \"quoted\"", app: "Safari", bundle: "com.apple.Safari", at: now), keep: 50)
    clips.add(Clip(files: ["/Users/me/a b.pdf", "/tmp/é"], app: "Finder", at: now), keep: 50)
    var picture = Clip(image: "ABC.png", at: now); picture.words = ""; picture.pinned = true; clips.add(picture, keep: 50)
    save("clipboard", clips)

    var books = BookState()
    var r = BookRecord(title: "Dune", path: "/a/Dune.pdf", bookmark: Data((0...255).map { UInt8($0) }), pageIndex: 12, pageCount: 604, lastOpened: now)
    r.pointX = 0.1; r.pointY = 700.33333333333337; r.scale = 1.25; r.bookmarks = [3, 9]; r.secondsRead = 812.123456; r.pagesTimed = 4
    books.upsert(r); books.currentID = r.id; books.shelve(r.id); books.frame = [10, 20.5, 800, 600]
    save("book", books)
    save("book-empty", BookState())

    save("awake", AwakeState(manual: AwakeSession(started: now, until: now + 60), apps: ["a.b"], schedule: AwakeSchedule(on: true, days: [3], from: 1320, to: 120)))
    var speak = SpeakState(); var answer = SpeakAnswer(prompt: Speak.prompts[0], answer: "Read.", date: now)
    answer.polished = "I would read."; answer.phrases = [SpeakPhrase(term: "a", why: "b")]; speak.record(answer); speak.asked = ["wis-why": now, "a": now]
    save("speak", speak)
    var wisdom = WisdomState(); wisdom.saved = [WisdomLine(text: "Calm.", source: "Me", origin: .saved)]; wisdom.hidden = ["classic-9"]
    wisdom.addFound([WisdomLine(text: "Slow is smooth.", source: "Book", page: 12, origin: .book)])
    wisdom.shown = ["classic-108": now, "classic-11": now, "classic-9": now]
    save("wisdom", wisdom)
    var float = FloatState(windows: [FloatWindowState(kind: .video, url: "https://youtu.be/x", x: 1.5, subtitles: "/a.srt")])
    float.remember(.x, frame: CGRect(x: 100, y: 80.5, width: 370, height: 660)); float.windows[0].site = .youtube
    save("float", float)
    var typed = TypedHabits(); typed.chose("app:WhatsApp", for: "wh"); typed.chose("2Awake", for: "Awá!")
    save("typed", typed)
    var person = Person(name: "Ana", service: .whatsapp, handle: "+61412345678"); person.draft = "half"; person.files = ["/tmp/a"]; person.handed = "x"; person.handedAt = now; person.chat = "c"
    save("people", PeopleState(people: [person, Person(name: "Jo", service: .link, handle: "https://a.b")]))
    var tray = FileTray(); tray.add([URL(fileURLWithPath: "/tmp/a b (1).pdf"), URL(fileURLWithPath: "/Users"), URL(fileURLWithPath: "/tmp/né&+;=#?%.txt")])
    save("tray", tray)
    var share = TrayShare(); _ = share.sync(files: [], shelf: [ShelfFile(["id": "1", "name": "x", "here": true, "path": "/s/1/x"])!], me: "a", folder: "/s")
    save("share", share)
    let hour = Int(now.timeIntervalSince1970) / 3600 * 3600, day = Int(now.timeIntervalSince1970 + 36000) / 86400 * 86400 - 36000
    let reply = """
    {"utc_offset_seconds":36000,"current":{"temperature_2m":24.3,"weather_code":2,"relative_humidity_2m":80},"hourly":{"time":[\(hour),\(hour + 3600)],"temperature_2m":[20,24.1],"weather_code":[0,2],"precipitation_probability":[0,null]},"daily":{"time":[\(day),\(day + 86400)],"weather_code":[61,3],"sunrise":[\(day + 20000),\(day + 106400)],"sunset":[\(day + 70000),\(day + 156400)],"temperature_2m_max":[27.1,-0.4],"temperature_2m_min":[18,-3.5],"precipitation_sum":[0.3,0]}}
    """
    struct Saved: Codable { var place: WeatherPlace?, report: WeatherReport?, hidden: Bool? } // as in Weather.swift
    save("weather", Saved(place: WeatherPlace(name: "Sydney", region: "New South Wales, Australia", latitude: -33.86785, longitude: 151.20732), report: WeatherReport.parse(Data(reply.utf8), now: now)!))
}

func show(_ d: Date?) -> String { d.map { String(Int(($0.timeIntervalSince1970 * 1000).rounded())) } ?? "-" }
func show(_ t: TimeInput) -> String {
    switch t { case .duration(let s): "d\(Int(s))"; case let .clock(h, m, a): "c\(h):\(m)\(a ? "?" : "")" }
}
let tools = ["timer", "book", "plan", "clipboard", "music", "tray", "feeds", "float", "awake", "stats", "speak"].map { (name: $0, id: $0) }
let people = [Person(name: "Mum", service: .messages, handle: "1"), Person(name: "Sam Lee", service: .whatsapp, handle: "2"), Person(name: "Jo", service: .email, handle: "3")]

/// One line in, everything the core makes of it out.
func answer(_ line: String) -> String {
    var out: [String] = []
    out.append(TimeInput.parse(line).map { show($0) + "=" + show($0.endDate(after: now, calendar: cal)) } ?? "-")
    out.append(TimeInput.parseLeading(line).map { show($0.0) + "|" + $0.name } ?? "-")
    let p = PlanInput.parse(line, now: now, calendar: cal); out.append(p.title + "@" + show(p.remindAt))
    let s = StudyPlan.parse(line); out.append("\(Int(s.plan.focus))/\(Int(s.plan.rest))x\(s.plan.rounds)|\(s.subject)")
    let quick: String = switch QuickCommand.parse(line, tools: tools, people: people, now: now, calendar: cal) {
    case nil: "-"
    case .timer(let t, let n)?: "timer \(show(t)) \(n)"
    case .link(let u)?: "link \(u.host ?? "")"
    case .tool(let t)?: "tool \(t)"
    case .note(let n)?: "note \(n)"
    case .remember(let n)?: "remember \(n)"
    case .todo(let t, let at)?: "todo \(t)@\(show(at))"
    case .about(let t)?: "about \(t)"
    case .study(let t)?: "study \(t)"
    case .message(let id, let t)?: "message \(people.first { $0.id == id }!.name)|\(t)"
    }
    out.append(quick)
    out.append(FloatURL.pastedLink(line).map { ($0.host ?? "").lowercased() + " " + (FeedSite.match($0)?.rawValue ?? "-") + " " + (FloatURL.youTubeID($0) ?? "-") + " \(FloatURL.looksLikeVideo($0))" } ?? "-")
    out.append(FloatURL.entry(line).map { $0.isFileURL ? "file" : ($0.host ?? "").lowercased() } ?? "-")
    out.append(Sum.answer(line).map(Sum.text) ?? "-")
    out.append(["Timer", "Clipboard", "Visual Studio Code", "Café Déjà", "WhatsApp", "Call mum tomorrow"].map { TypedSearch.score(line, name: $0, also: ["pomodoro", "copies"]).map(String.init) ?? "-" }.joined(separator: ","))
    out.append(OnDemand.minutes(line).map(String.init) ?? "-")
    out.append([.messages, .whatsapp, .telegram, .instagram, .email].map { People.handle(line, on: $0, region: "AU") ?? "-" }.joined(separator: ","))
    out.append([Unread.badge(line), Unread.title(line)].map { $0.map(String.init) ?? "-" }.joined(separator: ","))
    out.append(NookCommand(tool: "say", action: line, args: [line]).url.absoluteString)
    out.append(TextStyle.allCases.map { $0.apply(line) }.joined(separator: "¦"))
    out.append(Wisdom.clean(line) + "¦" + Wisdom.key(line) + "¦" + BookRecord.title(metadata: line, fileName: "f"))
    out.append(MeetingLink.find(in: [line])?.host ?? "-")
    return out.map { $0.replacingOccurrences(of: "\n", with: "⏎") }.joined(separator: "\t")
}

switch words.dropFirst().first {
case "fixtures": fixtures()
case "answers": while let line = readLine() { print(answer(line)) }
case "tables":
    for p in Speak.prompts { print(p.id, p.topic.rawValue, p.topic.label, p.topic.symbol, p.text, p.phrases.joined(separator: "|"), separator: "\t") }
    for l in Wisdom.classics { print(l.id, l.text, l.source, separator: "\t") }
    // At one in the afternoon: Swift counts days from midnight in Greenwich, so before 11 in Sydney it still has yesterday's.
    for d in 0..<400 { print(Wisdom.ofTheDay(Wisdom.classics, on: now + Double(d) * 86_400 + 43_200, calendar: cal)!.id) }
    for h in 0..<900 {
        let at = now + Double(h) * 40_000
        print(show(cal.startOfDay(for: at)), show(Plan.reviseDate(afterDays: 3, from: at, calendar: cal)), show(TimeInput.clock(hour: 2, minute: 30, ambiguous: false).endDate(after: at, calendar: cal)),
              show(AwakeSchedule(on: true, days: [1, 3, 7], from: 120, to: 150).nextChange(after: at, calendar: cal)), show(RemindWhen.monday.date(after: at, calendar: cal)), show(FirstDays.next(shown: h % 7, from: at, calendar: cal)))
    }
    for c in 0..<100 { print(SkyScene.words(c), SkyScene.symbol(c, night: c % 2 == 0)) }
    for s in stride(from: 0.0, to: 20_000, by: 37.3) { print(Fmt.short(s), Fmt.clock(s), Fmt.minutes(s), VideoTime.format(s), VideoTime.rate(s / 1000)) }
default: print("fixtures <folder> | answers | tables")
}
