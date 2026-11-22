import Foundation

// settings.json (GET/PUT /settings) and which model and effort the message box shows and sends
// (mobd docs/mobd-v3.md, "Settings"). "" means the default from settings.json; an empty default
// sends none, so the agent's own applies.

/// One agent's settings in settings.json.
struct AgentSettings: Codable, Equatable {
    var models: [String] = []
    var defaultModel = ""
    var defaultEffort = ""
    var permissions = "bypass"
}

/// settings.json: the runtime settings of agents and conversations, shared by every device.
struct MachineSettings: Codable, Equatable {
    var rev: Int64
    var defaultAgent: String
    var agents: [String: AgentSettings]
}

/// GET /settings: the file, and per agent its label, efforts and own defaults.
struct MachineSettingsInfo: Codable, Equatable {
    struct Agent: Codable, Equatable {
        var label: String
        /// nil or empty for an agent without an effort setting.
        var efforts: [String]?
        var agentDefaultModel: String?
        var agentDefaultEffort: String?
        /// The models the agent itself reports (ACP agents), offered to add.
        var agentModels: [String]?
        /// false: the agent cannot ask before acting (it decides on its own); nil (older mobd) means it can.
        var approvals: Bool?
    }
    /// Whether a supported agent is set up on the machine, enabled or not.
    struct Installed: Codable, Equatable, Identifiable {
        var name: String
        var label: String
        var state: String
        var enabled: Bool
        var detail: String?
        var install: String?
        /// "native" (mobd's own adapter) or "acp" (Agent Client Protocol).
        var `protocol`: String?
        /// Its config.json settings (feature agentOptions), drawn by AgentOptionRows.
        var options: [AgentOption]?
        var id: String { name }

        /// ready, disabled (installed, not enabled), missing, error.
        var stateLabel: String {
            ["disabled": "Installed, not enabled", "missing": "Not installed", "error": "Not working"][state] ?? state
        }
    }
    var settings: MachineSettings
    var agents: [String: Agent]
    var installed: [Installed]?
}

/// One of an agent's config.json settings (agents.<name>.<key>), drawn by its type.
struct AgentOption: Codable, Equatable, Identifiable {
    struct Choice: Codable, Equatable, Hashable {
        var value: String
        var label: String
    }
    var key: String
    var label: String
    var help: String?
    /// bool, choice, path, text or number.
    var type: String
    var choices: [Choice]?
    var value: OptionValue?
    /// Applies when mobd restarts.
    var restart: Bool?
    /// Set by a flag or environment variable on the computer: read-only.
    var overridden: Bool?
    var id: String { key }
}

/// An option's value: mobd sends strings, booleans or numbers; `other` is anything else in a config
/// section (args, env), kept so it does not break decoding.
enum OptionValue: Codable, Equatable {
    case string(String), bool(Bool), number(Double), other

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let d = try? c.decode(Double.self) { self = .number(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else { self = .other }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .bool(let b): try c.encode(b)
        case .number(let d): try c.encode(d)
        case .other: try c.encodeNil()
        }
    }

    var text: String {
        switch self {
        case .string(let s): s
        case .bool(let b): b ? "on" : "off"
        case .number(let d): d == d.rounded() ? String(Int(d)) : String(d)
        case .other: ""
        }
    }
}

struct TurnChoice: Equatable {
    var model = ""
    var effort = ""
}

enum TurnSettings {
    /// What the menus show: an open chat its conversation's values, a new chat this device's draft.
    static func shown(session: Session?, draftModel: String?, draftEffort: String?) -> TurnChoice {
        if let session { return TurnChoice(model: session.model ?? "", effort: session.effort ?? "") }
        return TurnChoice(model: draftModel ?? "", effort: draftEffort ?? "")
    }

    /// The models offered: the agent's list, plus a value in use that is no longer listed.
    static func menuModels(_ models: [String], current: String) -> [String] {
        !current.isEmpty && !models.contains(current) ? models + [current] : models
    }

    /// Applies a change to one agent's settings.
    static func with(_ s: MachineSettings, agent name: String, _ change: (inout AgentSettings) -> Void) -> MachineSettings {
        var s = s
        var a = s.agents[name] ?? AgentSettings()
        change(&a)
        s.agents[name] = a
        return s
    }

    /// Adds a typed model ID once; an error when it is not a model name.
    static func add(model raw: String, to models: [String]) -> Result<[String], ModelNameError> {
        let m = raw.trimmingCharacters(in: .whitespaces)
        guard m.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}$"#, options: .regularExpression) != nil else { return .failure(ModelNameError()) }
        return .success(models.contains(m) ? models : models + [m])
    }

    /// Agents a save would let run without asking that ask today (they need a confirmation).
    static func newlyUnguarded(_ before: MachineSettings, _ after: MachineSettings) -> [String] {
        before.agents.compactMap { name, a in
            a.permissions == "approve" && after.agents[name]?.permissions == "bypass" ? name : nil
        }.sorted()
    }
}

struct ModelNameError: Error, LocalizedError {
    var errorDescription: String? { "Model names use letters, digits and . _ : / - (no spaces)." }
}
