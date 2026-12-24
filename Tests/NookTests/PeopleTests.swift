import Foundation
import Testing
@testable import NookCore

struct PeopleTests {
    @Test(arguments: [
        ("0412 345 678", MessageService.whatsapp, "+61412345678"), ("+44 7700 900123", .whatsapp, "+447700900123"), ("0044 7700 900123", .messages, "+447700900123"),
        ("ana@example.com", .messages, "ana@example.com"), ("@ana.b", .instagram, "ana.b"), ("https://www.instagram.com/ana.b/", .instagram, "ana.b"), ("https://t.me/ana", .telegram, "ana"),
        ("ana@school.edu", .teams, "ana@school.edu"), ("https://discord.com/channels/@me/123", .link, "https://discord.com/channels/@me/123"),
    ])
    func handles(raw: String, service: MessageService, clean: String) { #expect(People.handle(raw, on: service, region: "AU") == clean) }

    @Test(arguments: [("mum", MessageService.whatsapp), ("12", .messages), ("ana", .email), ("two words", .instagram), ("", .telegram), ("hello", .link), ("file:///etc/hosts", .link), ("javascript://x", .link)])
    func notHandles(raw: String, service: MessageService) { #expect(People.handle(raw, on: service, region: "AU") == nil) }

    @Test func phones() {
        #expect(People.phone("(02) 9000 1234", region: "AU") == "+61290001234")
        #expect(People.phone("06 1234 5678", region: "IT") == "+390612345678")
        #expect(People.phone("212 555 0100", region: "US") == "+12125550100")
        #expect(People.phone("555 0100") == "5550100")
        #expect(People.same("+61 412 345 678", "0412345678"))
        #expect(!People.same("+61412345678", "+61412345679"))
        #expect(People.same("Ana@Example.com", "ana@example.com"))
    }

    @Test func links() {
        func p(_ s: MessageService, _ h: String) -> Person { Person(name: "Ana", service: s, handle: h) }
        let wa = People.links(to: p(.whatsapp, "+61412345678"), text: "be there at 5 & bring £5+")
        #expect(wa.app?.absoluteString == "whatsapp://send?phone=61412345678&text=be%20there%20at%205%20%26%20bring%20%C2%A35%2B")
        #expect(wa.web?.host() == "web.whatsapp.com")
        #expect(People.links(to: p(.telegram, "ana"), text: "hi").app?.absoluteString == "tg://resolve?domain=ana&text=hi")
        #expect(People.links(to: p(.telegram, "+61412345678")).app?.absoluteString == "tg://resolve?phone=61412345678")
        #expect(People.links(to: p(.instagram, "ana")).web?.absoluteString == "https://ig.me/m/ana")
        #expect(People.links(to: p(.teams, "ana@s.edu"), text: "hi").app?.absoluteString == "msteams:/l/chat/0/0?users=ana%40s.edu&message=hi")
        #expect(People.links(to: p(.messages, "+61412345678")).app?.scheme == "imessage")
        #expect(People.links(to: p(.email, "ana@s.edu"), text: "hi").app?.absoluteString == "mailto:ana@s.edu?body=hi")
        #expect(People.links(to: p(.link, "https://discord.com/channels/@me/1")).web != nil)
        #expect(People.links(to: p(.link, "discord://-/channels/@me/1")).app != nil)
    }

    @Test func finding() {
        let all = [Person(name: "Mum", service: .messages, handle: "1"), Person(name: "Sam Lee", service: .whatsapp, handle: "2"), Person(name: "Sam Lee Work", service: .teams, handle: "3"), Person(name: "Jo", service: .messages, handle: "4")]
        #expect(People.find("mum running late", in: all).map { [$0.person.name, $0.text] } == ["Mum", "running late"])
        #expect(People.find("Sam Lee Work: hi", in: all).map { [$0.person.name, $0.text] } == ["Sam Lee Work", "hi"])
        #expect(People.find("sam hi", in: all) == nil)
        #expect(People.find("jonas hi", in: all) == nil)
        #expect(People.find("mum", in: all)?.text == "")
        let now = TimeInputTests.now
        #expect(QuickCommand.parse("text mum on my way", tools: [], people: all, now: now) == .message(all[0].id, text: "on my way"))
        // Nobody by that name: still a to-do, as before.
        #expect(QuickCommand.parse("text dentist tomorrow", tools: [], people: all, now: now, calendar: TimeInputTests.utc) == .todo(title: "text dentist", at: PlanTests.at(4, 9)))
    }

    @Test func draftsSurvive() throws {
        var p = Person(name: "Ana", service: .whatsapp, handle: "+61412345678")
        p.draft = "half a thou"; p.files = ["/tmp/a.pdf"]
        let back = try JSONDecoder().decode(PeopleState.self, from: JSONEncoder().encode(PeopleState(people: [p])))
        #expect(back.people == [p] && back.people[0].hasDraft)
        #expect(try JSONDecoder().decode(PeopleState.self, from: Data("{}".utf8)).people.isEmpty)
    }

    @Test func counts() {
        #expect(Unread.badge("3") == 3); #expect(Unread.badge("•") == 1); #expect(Unread.badge("") == nil); #expect(Unread.badge("1,204") == 1204); #expect(Unread.badge("0") == nil)
        #expect(Unread.title("(3) WhatsApp") == 3); #expect(Unread.title("Inbox (1,012) - me@mail.com - Gmail") == 1012); #expect(Unread.title("Instagram") == nil)
        #expect(Unread.title("WhatsApp (Beta)") == nil); #expect(Unread.title("(20+) Facebook") == 20)
    }

    #if canImport(Darwin)
    /// A real archived string, made the way Messages makes them.
    @Test(arguments: ["Hello there", "Ünïcødé 👋", String(repeating: "long message ", count: 40)])
    func archivedText(text: String) {
        let data = NSArchiver.archivedData(withRootObject: NSAttributedString(string: text))
        #expect(MessageBody.text(data) == text.trimmingCharacters(in: .whitespaces))
    }
    @Test func brokenArchives() {
        #expect(MessageBody.text(Data()) == nil)
        #expect(MessageBody.text(Data("NSString".utf8)) == nil)
        var cut = NSArchiver.archivedData(withRootObject: NSAttributedString(string: String(repeating: "x", count: 300)))
        cut.removeLast(200)
        #expect(MessageBody.text(cut) == nil)
        #expect(MessageBody.date(700_000_000_000_000_000) == Date(timeIntervalSinceReferenceDate: 700_000_000))
    }
    #endif
}

struct RemindTests {
    @Test func presets() {
        let cal = TimeInputTests.utc, now = TimeInputTests.now // Thursday 14:00
        #expect(RemindWhen.evening.date(after: now, calendar: cal) == PlanTests.at(3, 18))
        #expect(RemindWhen.tomorrow.date(after: now, calendar: cal) == PlanTests.at(4, 9))
        #expect(RemindWhen.monday.date(after: now, calendar: cal) == PlanTests.at(7, 9))
        // On a Monday it means the one after; on a Sunday, tomorrow.
        #expect(RemindWhen.monday.date(after: PlanTests.at(7, 8), calendar: cal) == PlanTests.at(14, 9))
        #expect(RemindWhen.monday.date(after: PlanTests.at(6, 8), calendar: cal) == PlanTests.at(7, 9))
        #expect(!RemindWhen.offered(at: PlanTests.at(3, 19), calendar: cal).contains(.evening))
    }
    @Test func comingBack() throws {
        let now = TimeInputTests.now
        var item = PlanItem(kind: .todo, title: "Finish essay", now: now)
        item.whenApp = "com.apple.Safari"; item.about = PlanAbout(title: "Essay", url: "https://a.b", bundle: "com.apple.Safari", app: "Safari")
        #expect(Plan.waiting([item], for: "com.apple.Safari", now: now + 5).isEmpty)
        #expect(Plan.waiting([item], for: "com.apple.Safari", now: now + 90).count == 1)
        #expect(Plan.waiting([item], for: "com.apple.mail", now: now + 90).isEmpty)
        #expect(try JSONDecoder().decode(PlanItem.self, from: JSONEncoder().encode(item)) == item)
    }
    @Test func todayInOrder() {
        let now = TimeInputTests.now, cal = TimeInputTests.utc
        let all = [PlanItem(kind: .todo, title: "late", remindAt: PlanTests.at(2, 9), now: now), PlanItem(kind: .todo, title: "soon", remindAt: PlanTests.at(3, 16), now: now),
                   PlanItem(kind: .todo, title: "tomorrow", remindAt: PlanTests.at(4, 9), now: now), PlanItem(kind: .todo, title: "whenever", now: now)]
        #expect(Plan.today(all.reversed(), now: now, calendar: cal).map(\.title) == ["late", "soon"])
    }
    @Test func typed() {
        let now = TimeInputTests.now
        #expect(QuickCommand.parse("remind me about this tomorrow 4pm", tools: [], now: now) == .about("tomorrow 4pm"))
        #expect(QuickCommand.parse("remind me about this", tools: [], now: now) == .about(""))
        #expect(QuickCommand.parse("study chemistry 25/5x4", tools: [], now: now) == .study("chemistry 25/5x4"))
        if case .todo = QuickCommand.parse("study for the test tomorrow", tools: [], now: now) {} else { Issue.record("a to-do") }
    }
}

struct StudyTests {
    @Test(arguments: [
        ("25/5x4 chemistry", 25.0, 5.0, 4, "chemistry"), ("maths 50/10 x3", 50, 10, 3, "maths"), ("45m biology", 45, 5, 4, "biology"), ("chapter 5", 25, 5, 4, "chapter 5"),
        ("1h x2 essay", 60, 5, 2, "essay"), ("", 25, 5, 4, ""), ("2x history", 25, 5, 2, "history"), ("25mx3", 25, 5, 3, ""),
    ])
    func parsing(raw: String, focus: Double, rest: Double, rounds: Int, subject: String) {
        let r = StudyPlan.parse(raw)
        #expect(r.plan.focus == focus * 60 && r.plan.rest == rest * 60 && r.plan.rounds == rounds && r.subject == subject)
    }

    @Test func roundsFollowEachOther() {
        let start = TimeInputTests.now
        var t = NookTimer(name: "Maths", duration: 1500, start: start); t.study = StudyPlan(focus: 1500, rest: 300, rounds: 2)
        var now = start, seen: [String] = []
        for _ in 0..<2 { now = t.endDate!; let more = t.finish(at: now); #expect(more); seen.append(t.study!.label) }
        #expect(seen == ["Break", "Round 2 of 2"] && t.duration == 1500)
        now = t.endDate!
        let more = t.finish(at: now)
        #expect(!more && t.state == .finished)
        #expect(now == start + 1500 + 300 + 1500 && StudyPlan(focus: 1500, rest: 300, rounds: 2).total == 3300)
    }
    @Test func asleepThroughIt() {
        var t = NookTimer(name: "", duration: 1500, start: TimeInputTests.now); t.study = StudyPlan(focus: 1500, rest: 300, rounds: 4)
        let more = t.finish(at: t.endDate! + 7200)
        #expect(more)
        #expect(t.state == .paused && t.study!.resting && t.remaining(at: .now) == 300)
    }
    @Test func stoppedEarly() {
        let start = TimeInputTests.now
        var t = NookTimer(name: "", duration: 1500, start: start); t.study = StudyPlan(focus: 1500, rest: 300, rounds: 1)
        #expect(t.focused(at: start + 600) == 600)
        #expect(NookTimer(duration: 60, start: start).focused(at: start + 30) == 0)
        _ = t.finish(at: t.endDate!)
        #expect(t.focused(at: start + 1500) == 0)
    }
    @Test func log() {
        var log = StudyLog(); let cal = TimeInputTests.utc, now = TimeInputTests.now
        log.add(1500, of: "Maths", at: now); log.add(1500, of: "Art", at: now); log.add(600, of: "Art", at: now); log.add(20, of: "Blink", at: now); log.add(900, of: "Maths", at: now - 86_400)
        #expect(log.day(now, calendar: cal).map(\.subject) == ["Art", "Maths"] && log.total(on: now, calendar: cal) == 3600)
    }
}
