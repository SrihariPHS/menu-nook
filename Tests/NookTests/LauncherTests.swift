import Foundation
import Testing
@testable import NookCore

struct LauncherTests {
    @Test func iconWords() {
        #expect(LaunchIcon(words: ["app"]) == .app)
        #expect(LaunchIcon(words: ["Translucent"]) == .translucent)
        #expect(LaunchIcon(words: ["symbol", "star.fill"]) == .symbol("star.fill"))
        #expect(LaunchIcon(words: ["file", "~/My", "Icon.svg"]) == .file("~/My Icon.svg"))
        #expect(LaunchIcon(words: ["symbol"]) == nil)
        #expect(LaunchIcon(words: ["sparkles"]) == nil)
        #expect(LaunchIcon(words: LaunchIcon.symbol("bolt").words.split(separator: " ").map(String.init)) == .symbol("bolt"))
    }

    @Test func iconRoundTripsThroughJSON() throws {
        let item = LaunchItem(name: "Safari", path: "/Applications/Safari.app", icon: .symbol("safari"), tile: true)
        let back = try JSONDecoder().decode(LaunchItem.self, from: JSONEncoder().encode(item))
        #expect(back == item)
    }

    @Test func findsByNameThenPrefix() {
        let state = LauncherState(items: [
            LaunchItem(name: "Notes", path: "/a"), LaunchItem(name: "Notion", path: "/b"), LaunchItem(name: "No", path: "/c"),
        ])
        #expect(state.find("no")?.path == "/c")
        #expect(state.find("NOTI")?.path == "/b")
        #expect(state.find("xyz") == nil)
        #expect(state.find(String(state.items[1].id.uuidString.prefix(6)))?.path == "/b")
    }

    @Test func appName() {
        #expect(LaunchItem.name(for: "/Applications/Visual Studio Code.app") == "Visual Studio Code")
        #expect(LaunchItem.name(for: "/Users/me/Notes") == "Notes")
    }

    @Test func versions() {
        #expect(AppVersion.isNewer("v1.2.0", than: "1.1.9"))
        #expect(AppVersion.isNewer("1.10", than: "1.9"))
        #expect(!AppVersion.isNewer("1.2", than: "1.2.0"))
        #expect(!AppVersion.isNewer("1.0", than: "1.1"))
    }
}
