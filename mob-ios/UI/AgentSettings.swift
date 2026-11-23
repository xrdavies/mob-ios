import SwiftUI

/// One machine's agents (its mobd's settings.json, shared by every device): the default agent,
/// and per agent its models, default model and effort, and permissions, plus the agent's config.json
/// options from mobd (AgentOptionRows). Works for any paired machine, not only the active one;
/// `focus` scrolls to an agent.
struct AgentSettingsScreen: View {
    @Environment(AppState.self) private var app
    let machine: Machine
    var focus: String? = nil
    @State private var info: MachineSettingsInfo?
    @State private var edit: MachineSettings?
    @State private var adding: [String: String] = [:]
    @State private var message: (text: String, error: Bool)?
    @State private var saving = false
    /// Shown on the button for a moment after a save succeeds.
    @State private var justSaved = false
    @State private var confirm: [String]?
    /// Which agents mobd runs (config.json, mobd with remote maintenance).
    @State private var maintenance: MaintenanceModel?

    private func label(_ name: String) -> String { info?.agents[name]?.label ?? name }

    /// An empty default sends none: the agent's own applies.
    private func agentDefault(_ value: String?) -> String { value.map { "Agent's default (\($0))" } ?? "Agent's default" }

    private var client: APIClient { app.client(for: machine) }

    /// The agent's config.json options, when this mobd lists them and allows changing its config.
    @ViewBuilder
    private func optionRows(_ name: String) -> some View {
        if let m = maintenance, m.supported == true,
           let options = info?.installed?.first(where: { $0.name == name })?.options, !options.isEmpty {
            AgentOptionRows(name: name, options: options, model: m)
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
        Form {
            if machine.needsPairing {
                Text("Pair \(machine.name) again to change its agents.").foregroundStyle(.secondary)
            } else if let info, let edit {
                if let m = maintenance, m.supported == true, let config = m.config {
                    enabledSection(m, config, info)
                    RestartSection(model: m, name: machine.name)
                }
                Section {
                    Picker("Default agent", selection: binding(edit.defaultAgent) { s, v in s.defaultAgent = v }) {
                        ForEach(info.agents.keys.sorted(), id: \.self) { Text(label($0)).tag($0) }
                    }
                } footer: {
                    Text("Shared by every device paired with this machine. Each chat keeps the model and effort it started with; change them for one chat in its message box.")
                }
                ForEach(info.agents.keys.sorted(), id: \.self) { name in
                    if let a = edit.agents[name], let agent = info.agents[name] { agentSection(name, agent, a).id(name) }
                }
                let others = (info.installed ?? []).filter { $0.state != "ready" }
                if !others.isEmpty {
                    Section {
                        ForEach(others) { a in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(a.label)
                                    Spacer()
                                    Text(a.stateLabel).font(.caption).foregroundStyle(a.state == "error" ? .red : .secondary)
                                }
                                if let d = a.detail { Text(d).font(.caption).foregroundStyle(.secondary) }
                                if let cmd = a.install {
                                    Button { UIPasteboard.general.string = cmd } label: {
                                        Label(cmd, systemImage: "doc.on.doc").font(.caption.monospaced()).lineLimit(1)
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                            // Its program can be pointed at before it is turned on.
                            optionRows(a.name)
                        }
                    } header: {
                        Text("Other agents")
                    } footer: {
                        if maintenance?.supported == true {
                            Text("Install a missing agent on \(machine.name), then turn it on above. Tap a command to copy it.")
                        } else {
                            Text("Install on \(machine.name), add the agent to runners in mobd's config.json, then run mobd restart. Tap a command to copy it.")
                        }
                    }
                }
                if let message {
                    Section { Text(message.text).foregroundStyle(message.error ? .red : .green) }
                }
            } else if let message {
                Text(message.text).foregroundStyle(.red)
            } else {
                ProgressView()
            }
        }
        .onChange(of: info != nil) { _, loaded in
            // Opened from a chat's model menu: bring that agent into view.
            if loaded, let focus { withAnimation { proxy.scrollTo(focus, anchor: .top) } }
        }
        }
        .navigationTitle("\(machine.name) · Agents")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                // The button itself shows the save: Saving…, then ✓ Saved, then greyed out until a change.
                Button { save(confirmed: false) } label: {
                    if saving {
                        HStack(spacing: 6) { ProgressView(); Text("Saving…") }
                    } else if justSaved {
                        Label("Saved", systemImage: "checkmark").foregroundStyle(.green)
                    } else {
                        Text("Save")
                    }
                }
                .disabled(edit == nil || edit == info?.settings || saving || justSaved)
            }
        }
        .alert("Run without asking?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button("Allow and save", role: .destructive) { save(confirmed: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\((confirm ?? []).map(label).joined(separator: ", ")) will run commands and edit files on \(machine.name) without asking you first.")
        }
        .task(id: app.settingsTick) {
            await load()
            let m = maintenance ?? MaintenanceModel(client: client)
            maintenance = m
            await m.load()
        }
    }

    /// Agents on or off (mobd's runners): saved at once, applied by Restart to apply.
    @ViewBuilder
    private func enabledSection(_ m: MaintenanceModel, _ config: ConfigView, _ info: MachineSettingsInfo) -> some View {
        // The toggles show the saved choice (applied on restart), so a tap visibly does something.
        let running = config.effective.runners ?? []
        let runners = config.values?.runners ?? running
        let names = Array(Set(info.agents.keys).union((info.installed ?? []).map(\.name))).sorted()
        Section {
            ForEach(names, id: \.self) { name in
                let installed = info.installed?.first { $0.name == name }
                Toggle(isOn: Binding(get: { runners.contains(name) }, set: { on in
                    guard let next = Maintenance.runners(runners, name, on: on) else { return }
                    Task { _ = await m.save(["runners": next]) }
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label(name))
                        if runners.contains(name) != running.contains(name) {
                            Text(runners.contains(name) ? "On after restart" : "Off after restart").font(.caption).foregroundStyle(.orange)
                        } else if let s = installed, s.state != "ready" { Text(s.stateLabel).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .disabled(!config.canEdit("runners") || m.busy || (installed?.state == "missing" && !runners.contains(name)))
            }
            if let e = m.error { Text(e).font(.footnote).foregroundStyle(.red) }
        } header: {
            Text("Agents on \(machine.name)")
        } footer: {
            if !config.canEdit("runners") { Text("Set on \(machine.name) by a flag or the environment; change it there.") }
            else if runners.count == 1 { Text("At least one agent stays on.") }
        }
    }

    @ViewBuilder
    private func agentSection(_ name: String, _ agent: MachineSettingsInfo.Agent, _ a: AgentSettings) -> some View {
        Section {
            ForEach(a.models, id: \.self) { m in
                let remove = { update(name) { $0.models.removeAll { $0 == m }; if $0.defaultModel == m { $0.defaultModel = "" } } }
                HStack {
                    Text(m).font(.body.monospaced())
                    Spacer()
                    Button(action: remove) { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }
                        .buttonStyle(.borderless).accessibilityLabel("Remove \(m)")
                }
                .swipeActions { Button("Remove", role: .destructive, action: remove) }
            }
            HStack {
                TextField("Add a model ID", text: Binding(get: { adding[name] ?? "" }, set: { adding[name] = $0 }))
                    .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit { add(name, a.models) }
                Button("Add") { add(name, a.models) }.disabled((adding[name] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
            }
            let reported = (agent.agentModels ?? []).filter { !a.models.contains($0) }
            if !reported.isEmpty {
                Menu("Add a model \(agent.label) reports") {
                    ForEach(reported, id: \.self) { m in Button(m) { update(name) { $0.models.append(m) } } }
                }
            }
            Picker("Default model", selection: binding(a.defaultModel) { s, v in s = TurnSettings.with(s, agent: name) { $0.defaultModel = v } }) {
                Text(agentDefault(agent.agentDefaultModel)).tag("")
                ForEach(a.models, id: \.self) { Text($0).tag($0) }
            }
            if !(agent.efforts ?? []).isEmpty {
                Picker("Default effort", selection: binding(a.defaultEffort) { s, v in s = TurnSettings.with(s, agent: name) { $0.defaultEffort = v } }) {
                    Text(agentDefault(agent.agentDefaultEffort)).tag("")
                    ForEach(agent.efforts ?? [], id: \.self) { Text($0).tag($0) }
                }
            }
            if agent.approvals == false {
                VStack(alignment: .leading, spacing: 2) {
                    LabeledContent("Permissions", value: "Run without asking")
                    Text("\(agent.label) decides on its own and cannot ask you first.").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Picker("Permissions", selection: binding(a.permissions) { s, v in s = TurnSettings.with(s, agent: name) { $0.permissions = v } }) {
                    Text("Run without asking").tag("bypass")
                    Text("Ask before commands and edits").tag("approve")
                }
            }
            optionRows(name)
        } header: {
            Text(label(name))
        } footer: {
            let reported = agent.agentModels?.count ?? 0
            Text(a.models.isEmpty
                 ? (reported > 0 ? "No models listed: chats offer the \(reported == 1 ? "model" : "\(reported) models") \(agent.label) reports." : "No models listed: chats use the default model.")
                 : "Changes apply after Save.")
            + Text(optionNote(name))
        }
    }

    /// The options below the settings save at once and apply on restart, unlike Save.
    private func optionNote(_ name: String) -> String {
        guard maintenance?.supported == true, info?.installed?.first(where: { $0.name == name })?.options?.isEmpty == false else { return "" }
        return " Program settings save at once and apply when mobd restarts."
    }

    private func binding(_ value: String, _ set: @escaping (inout MachineSettings, String) -> Void) -> Binding<String> {
        Binding(get: { value }, set: { v in
            guard var e = edit else { return }
            set(&e, v)
            edit = e
            message = nil
        })
    }

    private func update(_ name: String, _ change: (inout AgentSettings) -> Void) {
        guard let e = edit else { return }
        edit = TurnSettings.with(e, agent: name, change)
        message = nil
    }

    private func add(_ name: String, _ models: [String]) {
        switch TurnSettings.add(model: adding[name] ?? "", to: models) {
        case .success(let next):
            update(name) { $0.models = next }
            adding[name] = ""
        case .failure(let e):
            message = (e.localizedDescription, true)
        }
    }

    private func load() async {
        do {
            let v = try await client.settings()
            info = v
            // Keep local edits unless another device saved meanwhile.
            if edit == nil || edit?.rev != v.settings.rev { edit = v.settings }
        } catch let e as URLError {
            message = ("Connect to \(machine.name) to change its agents. (\(readable(e)))", true)
        } catch {
            message = (readable(error), true)
        }
    }

    private func save(confirmed: Bool) {
        guard let info, let edit else { return }
        let risky = TurnSettings.newlyUnguarded(info.settings, edit)
        if !risky.isEmpty && !confirmed { return confirm = risky }
        saving = true
        Task {
            defer { saving = false }
            do {
                let saved = try await client.saveSettings(edit)
                self.info = saved
                self.edit = saved.settings
                message = nil
                justSaved = true
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    justSaved = false
                }
                app.checkHealth()
            } catch let e as APIError where e.code == "settings_changed" {
                self.edit = nil
                await load()
                message = ("Another device changed these settings. They are reloaded; make your change again.", true)
            } catch {
                message = (readable(error), true)
            }
        }
    }
}
