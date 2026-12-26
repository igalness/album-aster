import Testing
@testable import AsterCore

@Suite struct PassRestartTests {
    @Test func resumeWhileThePausedPassEndsStartsItOnce() {
        var restart = PassRestart()
        restart.resumed()
        let first = restart.ended(), second = restart.ended()
        #expect(first && !second)
    }

    @Test func pausedAgainStartsNothing() {
        var restart = PassRestart()
        restart.resumed()
        restart.paused()
        let again = restart.ended()
        #expect(!again)
    }

    @Test func aPassThatEndsByItselfStartsNothing() {
        var restart = PassRestart()
        let again = restart.ended()
        #expect(!again)
    }
}
