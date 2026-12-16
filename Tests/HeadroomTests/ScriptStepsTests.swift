import XCTest

@testable import Headroom

final class ScriptStepsTests: XCTestCase {
    func testEachScriptCommandHasOneHandler() {
        var steps: [String] = []
        steps += ScriptRunner.TimingStep.allCases.map(\.rawValue)
        steps += ScriptRunner.CopiesStep.allCases.map(\.rawValue)
        steps += ScriptRunner.MapStep.allCases.map(\.rawValue)
        steps += ScriptRunner.MenusStep.allCases.map(\.rawValue)
        steps += ScriptRunner.PlanStep.allCases.map(\.rawValue)
        steps += ScriptRunner.MeasuringStep.allCases.map(\.rawValue)
        steps += ScriptRunner.WindowStep.allCases.map(\.rawValue)
        steps += ScriptRunner.CardStep.allCases.map(\.rawValue)
        steps += ScriptRunner.UpdatesStep.allCases.map(\.rawValue)
        steps += ScriptAgents.AgentsStep.allCases.map(\.rawValue)
        steps += ScriptRunner.BackupStep.allCases.map(\.rawValue)
        XCTAssertEqual(steps.count, Set(steps).count, "Two script groups use the same command")
        for name in ["scanned", "backupstate", "found", "memory", "memoryshort", "agentswindow", "quit"] {
            XCTAssertTrue(steps.contains(name))
        }
    }
}
