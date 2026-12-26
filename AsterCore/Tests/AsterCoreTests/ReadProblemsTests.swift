import Foundation
import Testing
@testable import AsterCore

@Suite struct ReadProblemsTests {
    private struct Broken: Error {}

    @Test func aFailedReadIsNilAndRecorded() {
        let problems = ReadProblems()
        let value: Int? = ReadProblems.$current.withValue(problems) { ReadProblems.read { throw Broken() } }
        #expect(value == nil)
        #expect(!problems.isEmpty)
        #expect(problems.descriptions.count == 1)
    }

    @Test func aReadThatWorksRecordsNothing() {
        let problems = ReadProblems()
        #expect(ReadProblems.$current.withValue(problems) { ReadProblems.read { 3 } } == 3)
        #expect(problems.isEmpty)
    }

    /// A count given up because newer filters replaced it is not a failure.
    @Test func aCancelledReadIsNotAProblem() {
        let problems = ReadProblems()
        let value: Int? = ReadProblems.$current.withValue(problems) { ReadProblems.read { throw CancellationError() } }
        #expect(value == nil)
        #expect(problems.isEmpty)
    }
}
