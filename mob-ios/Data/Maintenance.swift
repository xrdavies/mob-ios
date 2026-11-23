import Foundation

// mobd's remote maintenance (mobd docs/remote-maintenance.md, feature "maintenance"): config.json's
// editable keys, and restart and upgrade as operations. Applying needs an idle computer (D6).

/// GET /config. Only the keys the phone changes are decoded; mobd sends more.
struct ConfigView: Codable, Equatable {
    struct Effective: Codable, Equatable {
        var runners: [String]?
    }
    /// config.json's values: the agents' sections, shown while a restart is pending.
    struct Values: Codable, Equatable {
        /// The saved agent list, applied by Restart to apply; nil when config.json leaves the default.
        var runners: [String]?
        var agents: [String: [String: OptionValue]]?
    }
    struct Rejected: Codable, Equatable {
        let at: String?
        let reason: String
    }
    let rev: String
    var values: Values? = nil
    let effective: Effective
    let editable: [String]
    let overridden: [String]
    let pendingRestart: Bool
    var canRestart: Bool? = nil
    var configError: String? = nil
    var lastRejected: Rejected? = nil

    /// The key can be changed from here: editable, and not set by a flag or the environment.
    func canEdit(_ key: String) -> Bool { editable.contains(key) && !overridden.contains(key) }
}

/// A restart or upgrade, read back with GET /maintenance/{id} after mobd comes back.
struct MaintenanceOp: Codable, Equatable {
    let id: String
    let action: String
    let state: String
    var step: String? = nil
    var error: String? = nil
    var code: String? = nil
    var version: String? = nil

    var running: Bool { state == "running" }
    var failed: Bool { state == "failed" || state == "rolled-back" }
}

/// GET /maintenance/latest, as `mobd upgrade --check --json`.
struct ReleaseCheck: Codable, Equatable {
    let current: String
    let latest: String
    let newer: Bool
    var notes: String? = nil
    let canUpgrade: Bool
    var reason: String? = nil
}

enum Maintenance {
    /// What an operation is doing or how it ended, in the words the apps use.
    static func text(_ op: MaintenanceOp) -> String {
        switch op.state {
        case "running":
            let steps = ["preparing": "Preparing", "checking": "Checking", "swapping": "Installing", "restarting": "Restarting", "rolling back": "Going back"]
            return "\(steps[op.step ?? ""] ?? "Working")…"
        case "done":
            return op.action == "upgrade" ? "Updated\(op.version.map { " to \($0)" } ?? "")" : "Restarted"
        case "rolled-back":
            return "Went back to the previous \(op.action == "upgrade" ? "version" : "settings")\(op.error.map { ": \($0)" } ?? "")"
        default:
            return op.error ?? "Failed"
        }
    }

    /// Running and queued tasks: restart and update wait until there are none.
    static func busy(_ q: QueueState?) -> Int { (q?.running?.count ?? 0) + (q?.queued?.count ?? 0) }

    static func tasksText(_ n: Int) -> String { "\(n) task\(n == 1 ? "" : "s") running" }

    /// The enabled agents with one turned on or off, in mobd's order; never empty.
    static func runners(_ current: [String], _ name: String, on: Bool) -> [String]? {
        let next = on ? (current.contains(name) ? current : current + [name]) : current.filter { $0 != name }
        return next.isEmpty ? nil : next
    }
}
