import Foundation
import Testing
@testable import AgentBarCore

@Suite struct UpdatePolicyTests {
    let key = Data(repeating: 7, count: 32).base64EncodedString()
    let url = "https://example.com/agentbar/appcast.xml"

    func feed(_ info: [String: Any], installed: Bool = true, otherCopy: URL? = nil) -> URL? {
        UpdatePolicy.feed(info, installed: installed, otherCopy: otherCopy)
    }

    @Test func aReleaseInApplicationsUpdates() {
        #expect(feed(["SUFeedURL": url, "SUPublicEDKey": key]) == URL(string: url))
    }

    @Test func aBuildWithoutAFeedDoesNot() {
        #expect(feed(["SUPublicEDKey": key]) == nil)
        #expect(feed(["SUFeedURL": "", "SUPublicEDKey": key]) == nil)
    }

    @Test func aMissingOrBrokenKeyStopsIt() {
        #expect(feed(["SUFeedURL": url]) == nil)
        #expect(feed(["SUFeedURL": url, "SUPublicEDKey": "not a key"]) == nil)
        #expect(feed(["SUFeedURL": url, "SUPublicEDKey": Data(repeating: 7, count: 31).base64EncodedString()]) == nil)
    }

    @Test func onlyHTTPS() {
        #expect(feed(["SUFeedURL": "http://example.com/appcast.xml", "SUPublicEDKey": key]) == nil)
        #expect(feed(["SUFeedURL": "file:///tmp/appcast.xml", "SUPublicEDKey": key]) == nil)
        #expect(feed(["SUFeedURL": "https:///appcast.xml", "SUPublicEDKey": key]) == nil)
    }

    @Test func notFromElsewhereOrBesideAnotherCopy() {
        #expect(feed(["SUFeedURL": url, "SUPublicEDKey": key], installed: false) == nil)
        #expect(feed(["SUFeedURL": url, "SUPublicEDKey": key], otherCopy: URL(fileURLWithPath: "/Applications/AgentBar.app")) == nil)
    }
}
