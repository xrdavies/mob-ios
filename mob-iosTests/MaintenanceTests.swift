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

    func testAgentOptionsAndSectionsDecode() throws {
        // An ACP agent without efforts, options of each kind, and config sections holding args and env.
        let settings = #"{"settings":{"rev":1,"defaultAgent":"codex","agents":{}},"agents":{"opencode":{"label":"OpenCode","efforts":null,"agentModels":["opencode/big-pickle"]}},"installed":[{"name":"opencode","label":"OpenCode","state":"ready","enabled":true,"protocol":"acp","options":[{"key":"bin","label":"Program","type":"path","value":"opencode","restart":true},{"key":"mode","label":"Mode","type":"choice","choices":[{"value":"exec","label":"exec"}],"value":"exec","overridden":true},{"key":"fast","label":"Fast","type":"bool","value":true},{"key":"n","label":"N","type":"number","value":3}]}]}"#
        let v = try APIClient.decoder.decode(MachineSettingsInfo.self, from: Data(settings.utf8))
        XCTAssertNil(v.agents["opencode"]?.efforts)
        XCTAssertNil(v.agents["opencode"]?.approvals, "older mobd: no approvals field")
        XCTAssertEqual(v.agents["opencode"]?.agentModels, ["opencode/big-pickle"])
        let o = try XCTUnwrap(v.installed?.first?.options)
        XCTAssertEqual(v.installed?.first?.protocol, "acp")
        XCTAssertEqual(o.map(\.value), [.string("opencode"), .string("exec"), .bool(true), .number(3)])
        XCTAssertEqual(o[3].value?.text, "3")
        XCTAssertEqual(o[1].overridden, true)
        let config = #"{"rev":"a","values":{"agents":{"opencode":{"bin":"/x/opencode","workdir":"/w"},"mine":{"protocol":"acp","args":["--acp"],"env":{"A":"1"}}}},"effective":{},"editable":["agents.opencode.bin"],"overridden":[],"pendingRestart":true}"#
        let c = try APIClient.decoder.decode(ConfigView.self, from: Data(config.utf8))
        XCTAssertEqual(c.values?.agents?["opencode"]?["bin"], .string("/x/opencode"))
        XCTAssertEqual(c.values?.agents?["mine"]?["args"], .other)
        XCTAssertTrue(c.canEdit("agents.opencode.bin"))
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
