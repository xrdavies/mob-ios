import SwiftUI

/// One computer's mobd from afar (mobd docs/remote-maintenance.md): its config, running tasks and the
/// restart or update in progress. Shared by the mobd screen and the Agents screen.
@MainActor @Observable
final class MaintenanceModel {
    let client: APIClient
    /// nil until loaded; false for a mobd without remote maintenance.
    private(set) var supported: Bool?
    private(set) var config: ConfigView?
    private(set) var tasks = 0
    private(set) var op: MaintenanceOp?
    var error: String?

    init(client: APIClient) { self.client = client }

    var busy: Bool { op?.running == true }

    func load() async {
        do {
            let health = try await client.health()
            supported = health.supports("maintenance")
            guard supported == true else { return }
            async let c = client.config()
            async let q = client.queue()
            config = try await c
            tasks = Maintenance.busy(try? await q)
        } catch {
            if supported == nil { self.error = readable(error) }
        }
    }

    /// Saves editable keys; true when saved.
    func save(_ changes: [String: Any]) async -> Bool {
        guard let config else { return false }
        error = nil
        do {
            try await client.saveConfig(rev: config.rev, changes: changes)
            await load()
            return true
        } catch let e as APIError where e.status == 409 {
            await load()
            error = "Another device changed this first. It is reloaded; make your change again."
        } catch {
            self.error = readable(error)
        }
        return false
    }

    /// Starts a restart or upgrade and follows it to the end; mobd is unreachable for a moment meanwhile.
    func run(_ action: String, version: String? = nil) async {
        error = nil
        do {
            let id = try await client.startMaintenance(action, version: version)
            var last = MaintenanceOp(id: id, action: action, state: "running", step: "preparing")
            op = last
            for _ in 0..<400 where last.running {
                try? await Task.sleep(for: .seconds(1.5))
                // Restarting: mobd does not answer for a few seconds.
                if let next = try? await client.operation(id) { last = next; op = next }
            }
        } catch let e as APIError where e.code == "tasks_running" {
            error = "Tasks are running; try again when they finish."
        } catch {
            self.error = readable(error)
        }
        await load()
    }
}

/// "Restart to apply" for config changes waiting for a restart, and how the last restart went.
struct RestartSection: View {
    let model: MaintenanceModel
    let name: String
    @State private var confirming = false

    var body: some View {
        if let config = model.config, config.pendingRestart || model.op != nil {
            Section {
                if let op = model.op, op.running || !config.pendingRestart {
                    HStack {
                        if op.running { ProgressView() }
                        Text(Maintenance.text(op)).foregroundStyle(op.failed ? .red : op.running ? .primary : .green)
                    }
                }
                if config.pendingRestart && config.canRestart != false {
                    Button("Restart to apply") { confirming = true }
                        .disabled(model.busy || model.tasks > 0)
                }
            } footer: {
                if config.pendingRestart {
                    Text(model.tasks > 0 ? "Changes apply when mobd on \(name) restarts · \(Maintenance.tasksText(model.tasks))" : "Changes apply when mobd on \(name) restarts.")
                }
            }
            .confirmationDialog("Restart mobd on \(name)?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Restart") { Task { await model.run("restart") } }
            } message: {
                Text("It is unreachable for a few seconds. If it does not come back with the new settings, it goes back to the last ones that worked.")
            }
        }
    }
}

/// mobd on one computer: version and Update, Restart, and what the last restart refused.
struct MaintenanceScreen: View {
    @Environment(AppState.self) private var app
    let machine: Machine
    @State private var model: MaintenanceModel?
    @State private var release: ReleaseCheck?
    @State private var checking = false
    @State private var confirm: String?

    var body: some View {
        Form {
            if machine.needsPairing {
                Text("Pair \(machine.name) again to manage its mobd.").foregroundStyle(.secondary)
            } else if let model {
                content(model)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("mobd")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model?.load(); await check() }
        .task {
            let m = model ?? MaintenanceModel(client: app.client(for: machine))
            model = m
            await m.load()
            if m.supported == true { await check() }
        }
        .confirmationDialog(confirm == "upgrade" ? "Update mobd on \(machine.name)?" : "Restart mobd on \(machine.name)?",
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button(confirm == "upgrade" ? "Update to \(release?.latest ?? "")" : "Restart") {
                let action = confirm ?? "restart"
                Task {
                    await model?.run(action, version: action == "upgrade" ? release?.latest : nil)
                    if action == "upgrade" { await check() }
                    app.checkHealth()
                }
            }
        } message: {
            Text(confirm == "upgrade"
                 ? "mobd downloads and checks the new version, then restarts on it. If it does not start, the previous version runs again."
                 : "It is unreachable for a few seconds.")
        }
    }

    @ViewBuilder
    private func content(_ model: MaintenanceModel) -> some View {
        if model.supported == false {
            Text("Update mobd on \(machine.name) to restart or update it from here: run mobd upgrade there, or the install command again.")
                .foregroundStyle(.secondary)
        } else if model.supported == nil {
            if let e = model.error { Text(e).foregroundStyle(.red) } else { ProgressView() }
        } else {
            Section {
                HStack {
                    Text("Version")
                    Spacer()
                    Text(release?.current ?? "…").foregroundStyle(.secondary)
                }
                if let release, release.newer {
                    if release.canUpgrade {
                        Button("Update to \(release.latest)") { confirm = "upgrade" }
                            .disabled(model.busy || model.tasks > 0)
                    } else {
                        Text("\(release.latest) available. \(release.reason ?? "")").font(.footnote).foregroundStyle(.secondary)
                    }
                } else if release != nil {
                    Label("Up to date", systemImage: "checkmark").foregroundStyle(.green)
                } else if checking {
                    ProgressView()
                }
            } header: {
                Text("Version")
            } footer: {
                if release?.newer == true && model.tasks > 0 { Text("Updates once no task runs · \(Maintenance.tasksText(model.tasks))") }
            }
            Section {
                if let op = model.op {
                    HStack {
                        if op.running { ProgressView() }
                        Text(Maintenance.text(op)).foregroundStyle(op.failed ? .red : op.running ? .primary : .green)
                    }
                }
                Button("Restart mobd") { confirm = "restart" }
                    .disabled(model.busy || model.tasks > 0 || model.config?.canRestart == false)
            } footer: {
                if model.config?.canRestart == false {
                    Text("mobd runs in a terminal on \(machine.name); restart it there.")
                } else if model.tasks > 0 {
                    Text("Possible once no task runs · \(Maintenance.tasksText(model.tasks))")
                }
            }
            if let config = model.config {
                if config.pendingRestart {
                    Section { Text("Changed settings apply after a restart.").foregroundStyle(Color.waiting) }
                }
                if let rejected = config.lastRejected {
                    Section("Last change refused") { Text(rejected.reason).font(.footnote).foregroundStyle(.red) }
                }
                if let e = config.configError {
                    Section("config.json") { Text(e).font(.footnote).foregroundStyle(.red) }
                }
            }
            if let e = model.error { Section { Text(e).foregroundStyle(.red) } }
        }
    }

    private func check() async {
        guard let model, model.supported == true else { return }
        checking = true
        defer { checking = false }
        release = try? await model.client.latestRelease()
    }
}
