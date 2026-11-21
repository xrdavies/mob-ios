import XCTest
@testable import mob_ios

final class MaintenanceTests: XCTestCase {
    func testConfigDecodesTheKeysThePhoneUses() throws {
        let json = #"{"rev":"a1","values":{"runners":["codex"]},"effective":{"runners":["codex","claude"],"workdir":"/w","maxRunning":1},"editable":["runners","workdir"],"overridden":["workdir"],"pendingRestart":true,"canRestart":true,"lastRejected":{"at":"2026-11-20T00:00:00Z","reason":"did not answer"}}"#
        let c = try APIClient.decoder.decode(ConfigView.self, from: Data(json.utf8))
        XCTAssertEqual(c.effective.runners, ["codex", "claude"])
        XCTAssertTrue(c.canEdit("runners"))
        XCTAssertFalse(c.canEdit("workdir"), "overridden keys are read-only")
        XCTAssertFalse(c.canEdit("listen"))
        XCTAssertEqual(c.lastRejected?.reason, "did not answer")
    }

    func testOperationAndReleaseDecode() throws {
        let op = try APIClient.decoder.decode(MaintenanceOp.self, from: Data(#"{"id":"x","action":"upgrade","state":"rolled-back","error":"did not start","startedAt":"2026-11-20T00:00:00Z"}"#.utf8))
        XCTAssertTrue(op.failed)
        XCTAssertEqual(Maintenance.text(op), "Went back to the previous version: did not start")
        let r = try APIClient.decoder.decode(ReleaseCheck.self, from: Data(#"{"current":"0.5.2","latest":"0.5.3","newer":true,"canUpgrade":false,"reason":"installed with a package"}"#.utf8))
        XCTAssertTrue(r.newer)
        XCTAssertFalse(r.canUpgrade)
    }

    func testOperationText() {
        XCTAssertEqual(Maintenance.text(MaintenanceOp(id: "1", action: "restart", state: "running", step: "restarting")), "Restarting…")
        XCTAssertEqual(Maintenance.text(MaintenanceOp(id: "1", action: "upgrade", state: "running", step: "swapping")), "Installing…")
        XCTAssertEqual(Maintenance.text(MaintenanceOp(id: "1", action: "restart", state: "done")), "Restarted")
        XCTAssertEqual(Maintenance.text(MaintenanceOp(id: "1", action: "upgrade", state: "done", version: "0.5.3")), "Updated to 0.5.3")
        XCTAssertEqual(Maintenance.text(MaintenanceOp(id: "1", action: "restart", state: "failed", error: "needs attention")), "needs attention")
    }

    func testRunnersToggleKeepsOneAgentOn() {
        XCTAssertEqual(Maintenance.runners(["codex"], "claude", on: true), ["codex", "claude"])
        XCTAssertEqual(Maintenance.runners(["codex", "claude"], "codex", on: false), ["claude"])
        XCTAssertEqual(Maintenance.runners(["codex"], "codex", on: true), ["codex"])
        XCTAssertNil(Maintenance.runners(["codex"], "codex", on: false), "the last agent stays on")
    }

    func testBusyCountsRunningAndQueued() {
        let t = AgentTask(id: "t", sessionId: "s", runner: "codex", status: "running")
        XCTAssertEqual(Maintenance.busy(QueueState(running: [t], queued: [t, t])), 3)
        XCTAssertEqual(Maintenance.busy(nil), 0)
        XCTAssertEqual(Maintenance.tasksText(1), "1 task running")
    }
}
