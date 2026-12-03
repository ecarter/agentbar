import Testing
@testable import AgentBarCore

@Suite struct UpdateNoticeTests {
    func notice(_ choice: UpdateNotice.Choice? = nil) -> UpdateNotice {
        var n = UpdateNotice()
        n.found("9.9")
        if let choice { n.chose(choice) }
        return n
    }

    @Test func nothingAtFirst() { #expect(UpdateNotice().version == nil) }
    @Test func aFoundUpdateIsShown() { #expect(notice().version == "9.9") }
    @Test func laterKeepsIt() { #expect(notice(.remindLater).version == "9.9") }
    @Test func aFailedInstallKeepsIt() { #expect(notice(.install).version == "9.9") }
    @Test func skippingClearsIt() { #expect(notice(.skip).version == nil) }

    @Test func findingNothingClearsIt() {
        var n = notice()
        n.foundNothing()
        #expect(n.version == nil)
    }

    @Test func aNewerOneReplacesIt() {
        var n = notice(.remindLater)
        n.found("9.10")
        #expect(n.version == "9.10")
    }
}
