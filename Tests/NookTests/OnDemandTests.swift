import Foundation
import Testing
@testable import NookCore

struct OnDemandTests {
    @Test func stopsOnlyWhenUnused() {
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(OnDemand.ends(after: 15, inUse: false, from: now) == now.addingTimeInterval(900))
        #expect(OnDemand.ends(after: 15, inUse: true, from: now) == nil && OnDemand.ends(after: 0, inUse: false, from: now) == nil)
    }
    @Test func readsHowLong() {
        #expect(OnDemand.minutes("15m") == 15 && OnDemand.minutes("1h") == 60 && OnDemand.minutes("2 hours") == 120 && OnDemand.minutes("90") == 90 && OnDemand.minutes("Never") == 0)
        #expect(OnDemand.minutes("soon") == nil && OnDemand.minutes("99h") == nil && OnDemand.minutes("") == nil && OnDemand.minutes("5 days") == nil && OnDemand.minutes("9999999999999999999h") == nil)
    }
    @Test func seesOtherDevicesButNotItself() {
        let port = 48480
        #expect(OnDemand.othersConnected("p679\nf5\nn10.0.0.2:48480->10.0.0.9:60132\n", port: port))
        // Nook's own window, Tandem asking another computer, and nothing at all.
        #expect(!OnDemand.othersConnected("n127.0.0.1:48480->127.0.0.1:5000\nn[::1]:48480->[::1]:5001\nn10.0.0.2:57721->10.0.0.9:48480\n", port: port))
        #expect(!OnDemand.othersConnected("n*:48480\n", port: port) && !OnDemand.othersConnected("", port: port))
    }
    @Test func knowsWhatStartsAtLogin() {
        let list = "disabled services = {\n\t\t\"com.a.node\" => disabled\n\t\t\"com.b.node\" => enabled\n\t\t\"com.old\" => true\n\t}"
        #expect(!OnDemand.startsAtLogin("com.a.node", disabled: list) && OnDemand.startsAtLogin("com.b.node", disabled: list) && OnDemand.startsAtLogin("com.new", disabled: list) && !OnDemand.startsAtLogin("com.old", disabled: list))
    }
    @Test func fitsAScreen() {
        let room = CGSize(width: 1400, height: 800)
        #expect(ScreenFit.size(CGSize(width: 1920, height: 1080), inside: room, near: CGSize(width: 960, height: 600)) == CGSize(width: 960, height: 540))
        #expect(ScreenFit.size(CGSize(width: 1080, height: 2400), inside: room, near: CGSize(width: 900, height: 900)) == CGSize(width: 360, height: 800))
        #expect(ScreenFit.size(.zero, inside: room, near: room) == room)
    }
}
