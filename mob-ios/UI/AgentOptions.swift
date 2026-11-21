import SwiftUI

/// An agent's config.json settings as mobd lists them (feature agentOptions, mobd
/// docs/agent-adapters.md): a row per option by its type, saved to agents.<name>.<key> and applied
/// by Restart to apply. No agent names here: what an agent offers comes from mobd.
struct AgentOptionRows: View {
    let name: String
    let options: [AgentOption]
    let model: MaintenanceModel
    @State private var editing: AgentOption?
    @State private var draft = ""

    private func key(_ o: AgentOption) -> String { "agents.\(name).\(o.key)" }

    private func canEdit(_ o: AgentOption) -> Bool {
        o.overridden != true && model.config?.canEdit(key(o)) == true && !model.busy
    }

    /// What config.json will apply (shown while a restart is pending), else what runs.
    private func value(_ o: AgentOption) -> OptionValue? {
        model.config?.values?.agents?[name]?[o.key] ?? o.value
    }

    private func save(_ o: AgentOption, _ v: Any) {
        Task { _ = await model.save([key(o): v]) }
    }

    var body: some View {
        ForEach(options) { o in
            row(o).disabled(!canEdit(o))
        }
        .alert(editing?.label ?? "", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField(editing?.label ?? "", text: $draft)
                .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                .keyboardType(editing?.type == "number" ? .decimalPad : .default)
            Button("Save") {
                guard let o = editing else { return }
                let v = draft.trimmingCharacters(in: .whitespaces)
                save(o, v.isEmpty ? NSNull() : o.type == "number" ? (Double(v) as Any? ?? v) : v)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(editing?.help ?? "") Empty goes back to the default.")
        }
    }

    @ViewBuilder
    private func row(_ o: AgentOption) -> some View {
        let v = value(o)
        switch o.type {
        case "bool":
            Toggle(isOn: Binding(get: { v == .bool(true) }, set: { save(o, $0) })) { labels(o) }
        case "choice" where !(o.choices ?? []).isEmpty:
            Picker(selection: Binding(get: { v?.text ?? "" }, set: { save(o, $0) })) {
                ForEach(o.choices ?? [], id: \.self) { Text($0.label).tag($0.value) }
            } label: { labels(o) }
        default:
            Button {
                draft = v?.text ?? ""
                editing = o
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    labels(o)
                    Text(v?.text.isEmpty == false ? v!.text : "Not set").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("agent-option-\(name)-\(o.key)")
        }
    }

    private func labels(_ o: AgentOption) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(o.label)
            if o.overridden == true {
                Text("Set on the computer; change it there.").font(.caption).foregroundStyle(.secondary)
            } else if let h = o.help {
                Text(h).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
