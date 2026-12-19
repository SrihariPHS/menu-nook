import Foundation
import Testing
@testable import NookCore

struct MeetingLinkTests {
    @Test func findsTheCall() {
        #expect(MeetingLink.find(in: [nil, "", "Join here: https://us02web.zoom.us/j/8123456789?pwd=abc."])?.host == "us02web.zoom.us")
        #expect(MeetingLink.find(in: ["https://meet.google.com/abc-defg-hij"]) != nil)
        #expect(MeetingLink.find(in: ["Room 4", "Notes <https://teams.microsoft.com/l/meetup-join/19%3ameeting/0>"]) != nil)
        #expect(MeetingLink.find(in: ["https://facetime.apple.com/join#v=1&p=abc"]) != nil)
        #expect(MeetingLink.find(in: ["https://school.webex.com/meet/teacher"]) != nil)
    }
    @Test func theEventsOwnLinkComesFirst() {
        #expect(MeetingLink.find(in: ["https://zoom.us/j/1", "https://meet.google.com/abc-defg-hij"])?.path == "/j/1")
    }
    @Test func nothingElseIsACall() {
        for text in ["https://zoom.us/pricing", "https://example.com/zoom.us/j/1", "https://zoom.us.example.com/j/1", "http://zoom.us/j/1", "https://me@zoom.us/j/1", "https://meet.google.com", "Lunch at 1", "https://notzoom.us/j/1"] {
            #expect(MeetingLink.find(in: [text]) == nil, "\(text)")
        }
    }
}
