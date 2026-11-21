import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var editing: Machine?
    @State private var pairing: PairRequest?
    @State private var deleting: Machine?
    /// Opened once the edit sheet has gone (two sheets cannot be presented at once).
    @State private var afterEdit: PairRequest?
    @State private var notificationsAllowed = true

    var body: some View {
        NavigationStack {
            Form {
                if app.activeMachine != nil { status }
                Section("Machines") {
                    if app.machines.isEmpty {
                        Text("No office computer yet. Run mobd link on the computer that runs the agent, then add it with the link or QR code.").foregroundStyle(.secondary)
                    }
                    ForEach(app.machines) { m in
                        // The row selects the machine; the route line has its own "Use …" button.
                        HStack(spacing: 12) {
                            Image(systemName: m.id == app.activeMachineId ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(m.id == app.activeMachineId ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.name).foregroundStyle(.primary)
                                RouteLine(machine: m)
                                if m.needsPairing && m.addresses.count == 1 {
                                    Label("Needs pairing", systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption).foregroundStyle(Color.waiting)
                                }
                            }
                            Spacer()
                            if m.needsPairing {
                                Button("Pair again") { pairing = PairRequest(machine: m) }.buttonStyle(.borderless)
                            }
                            Button { editing = m } label: { Image(systemName: "pencil") }
                                .buttonStyle(.borderless).accessibilityLabel("Edit \(m.name)")
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { app.selectMachine(m.id) }
                        .accessibilityAddTraits(.isButton)
                        .contextMenu {
                            RouteMenuItems(machine: m)
                            if m.addresses.count > 1 { Divider() }
                            Button { editing = m } label: { Label("Edit", systemImage: "pencil") }
                            Button { pairing = PairRequest(machine: m) } label: { Label("Pair again or add address", systemImage: "qrcode.viewfinder") }
                            Button(role: .destructive) { deleting = m } label: { Label("Remove", systemImage: "trash") }
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) { deleting = m }
                            Button("Pair again") { pairing = PairRequest(machine: m) }
                        }
                    }
                    Button { pairing = PairRequest(machine: nil) } label: { Label("Add machine", systemImage: "plus") }
                }
                Section {
                    if !notificationsAllowed {
                        Button("Turn on notifications") { openURL(URL(string: UIApplication.openNotificationSettingsURLString)!) }
                    }
                } header: {
                    Text("Notifications")
                } footer: {
                    Text("Mob notifies you when the agent asks something or a task finishes, on every office computer in the list. While Mob is open this is immediate. In the background iOS does not allow a live connection, so Mob checks when iOS lets it refresh, usually every 15 minutes or more.")
                }
                SavedConversationsSection()
                Section {
                    NavigationLink("Log") { LogView() }
                } footer: {
                    Text("Connections, event streams, live view and errors, for troubleshooting.")
                }
                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    NavigationLink("Acknowledgements") { AcknowledgementsView() }
                }
            }
            .navigationTitle("Settings")
            .sheet(item: $editing, onDismiss: {
                pairing = afterEdit
                afterEdit = nil
            }) { m in
                MachineEditor(initial: m, onSave: { app.save($0) }, onPairAgain: { afterEdit = PairRequest(machine: m) }, onRemove: { app.delete(m) })
            }
            .sheet(item: $pairing) { PairingSheet(existing: $0.machine) }
            .confirmationDialog("Remove \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Remove", role: .destructive) { if let m = deleting { app.delete(m) } }
            } message: {
                Text("Removes it from this phone, and this phone from its device list. Chats stay on the office computer.")
            }
            .task(id: phase) { notificationsAllowed = await app.notifier.allowed() }
        }
    }

    private var status: some View {
        Section("Status") {
            HStack(spacing: 8) {
                Circle().fill(app.isConnected ? Color.success : .red).frame(width: 10, height: 10)
                Text(app.isConnected ? "Connected to \(app.activeMachine?.name ?? "")" : "Not connected")
                    .foregroundStyle(app.isConnected ? Color.primary : .red)
            }
            if let e = app.healthError { Text(e).font(.caption).foregroundStyle(.red) }
            if let m = app.activeMachine, m.needsPairing {
                Text("mobd on \(m.name) does not accept this device. Run mobd link on the office computer and pair again.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Pair again") { pairing = PairRequest(machine: m) }
            }
            if let h = app.health {
                let runners = (h.runners ?? []).map { $0.title + ($0.available == false ? " (unavailable)" : "") }.joined(separator: ", ")
                LabeledContent("Runners", value: runners.isEmpty ? (h.runner ?? "—") : runners)
                if !h.problems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Needs attention on the office computer").font(.subheadline.weight(.semibold)).foregroundStyle(Color.waiting)
                        ForEach(h.problems, id: \.label) { p in
                            Label {
                                VStack(alignment: .leading) {
                                    Text(p.label)
                                    if !p.detail.isEmpty { Text(p.detail).font(.caption).foregroundStyle(.secondary) }
                                }
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.waiting)
                            }
                        }
                    }
                }
            }
            Button { app.checkHealth() } label: {
                HStack {
                    Text(app.isCheckingHealth ? "Testing connection…" : "Test connection")
                    if app.isCheckingHealth { Spacer(); ProgressView().accessibilityHidden(true) }
                }
            }
            .disabled(app.isCheckingHealth || app.activeMachine?.needsPairing == true)
            .accessibilityIdentifier("testConnection")
        }
    }
}

/// Which machine the pairing sheet is for; nil machine adds a new one.
struct PairRequest: Identifiable {
    let id = UUID()
    let machine: Machine?
}

/// Name and live view quality of a paired machine; its address comes from pairing.
private struct MachineEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var app
    @State var machine: Machine
    @State private var quality: LiveQuality = .auto
    @State private var removing = false
    /// The address being renamed, and the name typed so far.
    @State private var renaming: MachineAddress?
    @State private var newLabel = ""
    let onSave: (Machine) -> Void
    let onPairAgain: () -> Void
    let onRemove: () -> Void

    init(initial: Machine, onSave: @escaping (Machine) -> Void, onPairAgain: @escaping () -> Void, onRemove: @escaping () -> Void) {
        _machine = State(initialValue: initial)
        _quality = State(initialValue: LiveQuality(rawValue: initial.liveQuality ?? "") ?? .auto)
        self.onSave = onSave
        self.onPairAgain = onPairAgain
        self.onRemove = onRemove
    }

    private func startRename(_ a: MachineAddress) {
        newLabel = a.label ?? ""
        renaming = a
    }

    private func removeAddress(_ a: MachineAddress) {
        app.removeAddress(machine.id, a.id)
        machine.addresses.removeAll { $0.id == a.id }
        if !machine.addresses.contains(where: { $0.id == machine.route }) { machine.route = nil }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (Office computer)", text: $machine.name)
                }
                Section {
                    ForEach(machine.addresses) { a in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(machine.label(a))
                                Spacer()
                                if a.id == machine.address?.id { Text("In use").font(.caption).foregroundStyle(.secondary) }
                            }
                            Text(a.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            if a.needsPairing {
                                Label("Needs pairing", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Color.waiting)
                            }
                        }
                        .swipeActions {
                            if machine.addresses.count > 1 {
                                Button("Remove", role: .destructive) { removeAddress(a) }
                            }
                            Button("Rename") { startRename(a) }.tint(.accentColor)
                        }
                        .contextMenu {
                            Button { startRename(a) } label: { Label("Rename", systemImage: "pencil") }
                            if machine.addresses.count > 1 {
                                Button(role: .destructive) { removeAddress(a) } label: { Label("Remove", systemImage: "trash") }
                            }
                        }
                    }
                    Button("Add address…") {
                        onPairAgain()
                        dismiss()
                    }
                } header: {
                    Text("Addresses")
                } footer: {
                    Text("Each address is paired on its own, so the device credential never goes to an address it was not paired on. To add one, run mobd link (or mobd link --lan) on the office computer and scan its code. Swipe or long-press an address to rename or remove it; long-press the machine in the list to choose which address Mob uses.")
                }
                Section {
                    NavigationLink { AgentSettingsScreen(machine: machine) } label: { Label("Agents", systemImage: "cpu") }
                    NavigationLink { MaintenanceScreen(machine: machine) } label: { Label("mobd", systemImage: "server.rack") }
                } footer: {
                    Text("Agents: which run, their models, effort and permissions, shared by every device. mobd: its version, Update and Restart.")
                }
                Section {
                    Picker("Quality", selection: $quality) {
                        ForEach(LiveQuality.allCases) { q in
                            Text(q.label).tag(q)
                        }
                    }
                } header: {
                    Text("Live desktop quality")
                } footer: {
                    Text("\(quality.hint). Applies at once; an open live view reconnects.")
                }
                Section {
                    Button("Remove machine", role: .destructive) { removing = true }
                } footer: {
                    Text("Removes it from this phone, and this phone from its device list. Chats stay on the office computer.")
                }
            }
            .alert("Rename address", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField(renaming?.kind.rawValue ?? "", text: $newLabel)
                Button("Cancel", role: .cancel) {}
                Button("Rename") {
                    if let r = renaming, let i = machine.addresses.firstIndex(where: { $0.id == r.id }) {
                        let l = newLabel.trimmingCharacters(in: .whitespaces)
                        machine.addresses[i].label = l.isEmpty ? nil : l
                    }
                }
            } message: {
                Text("\(renaming?.url ?? "")\nLeave empty to show \(renaming?.kind.rawValue ?? "").")
            }
            .confirmationDialog("Remove \(machine.name)?", isPresented: $removing, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    onRemove()
                    dismiss()
                }
            }
            // Like the desktop app: the quality applies at once (Save only renames).
            .onChange(of: quality) { _, new in app.setLiveQuality(machine.id, new) }
            .navigationTitle(machine.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var m = machine
                        m.name = m.name.trimmingCharacters(in: .whitespaces).isEmpty ? "Office computer" : m.name.trimmingCharacters(in: .whitespaces)
                        onSave(m)
                        dismiss()
                    }
                }
            }
        }
    }
}

/// Pairs this device with an office computer from the link or QR code printed by `mobd link`.
struct PairingSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// The machine to pair again; nil adds one (or pairs again the saved machine of that office).
    let existing: Machine?
    @State private var text = ""
    @State private var link: PairLink?
    @State private var linkError: String?
    @State private var deviceName = UIDevice.current.name
    @State private var officeName = ""
    @State private var confirmed = false
    @State private var busy = false
    @State private var error: String?
    @State private var scanning = false

    /// The saved machine this pairing replaces.
    private var target: Machine? {
        existing ?? link.flatMap { l in app.machines.first { $0.serverId == l.serverId } }
    }

    /// The link is another address of the saved office: pairing adds it to the same row.
    private var newAddress: Bool {
        guard let t = target, !otherOffice, t.serverId != nil, let link, let url = URL(string: link.origin) else { return false }
        return !t.addresses.contains { sameOrigin(APIClient.normalize($0.url), url) }
    }

    /// The link belongs to another office than the one saved.
    private var otherOffice: Bool {
        guard let id = target?.serverId, let link else { return false }
        return id != link.serverId
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("http(s)://…/pair#v=1&…", text: $text, axis: .vertical)
                        .lineLimit(1...4).font(.callout.monospaced())
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    HStack {
                        Button { if let s = UIPasteboard.general.string { text = s } } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                        Spacer()
                        Button { scanning = true } label: { Label("Scan QR code", systemImage: "qrcode.viewfinder") }
                    }
                    .buttonStyle(.borderless)
                } header: {
                    Text("Pairing link")
                } footer: {
                    if let linkError { Text(linkError).foregroundStyle(.red) } else {
                        Text("On the office computer run mobd link. It prints a QR code and a link; each works once.")
                    }
                }
                if let link { office(link) }
                Section {
                    TextField("Device name", text: $deviceName)
                } header: {
                    Text("This device")
                } footer: {
                    Text("Shown on the office computer in the list of paired devices.")
                }
                Section {
                    Button {
                        start()
                    } label: {
                        HStack {
                            Text(target == nil ? "Pair" : newAddress ? "Add address" : "Pair again")
                            if busy { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(link == nil || busy || (otherOffice && !confirmed) || PairLink.validName(deviceName) == nil)
                    if let error { Text(error).font(.caption).foregroundStyle(.red) }
                } footer: {
                    Text("mobd link prints the same kind of link for every way of reaching the office computer: its LAN, VPN or Tailscale address, or a self-hosted Tailscale Funnel HTTPS address. MOB relay — coming soon.")
                }
            }
            .navigationTitle(existing == nil ? "Add machine" : "Pair \(existing?.name ?? "") again")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onChange(of: text) { parse() }
            .sheet(isPresented: $scanning) {
                QRScannerSheet { code in
                    guard (try? PairLink.parse(code)) != nil else { return false }
                    text = code
                    return true
                }
            }
            .interactiveDismissDisabled(busy)
        }
    }

    @ViewBuilder private func office(_ link: PairLink) -> some View {
        Section("Office computer") {
            LabeledContent("Address", value: link.origin)
            if link.isInsecure {
                warning("Not encrypted: use only on a trusted network or a Tailscale/VPN address.")
            }
            if let t = target, newAddress {
                Text("Adds this address to \(t.name) as \(AddressKind.of(link.origin).rawValue), next to \(t.addresses.map { t.label($0) }.joined(separator: ", ")). Mob uses it from now on; long-press \(t.name) in the machine list to switch.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let t = target, otherOffice {
                warning("This link is for a different office than the one saved as \(t.name). Pairing replaces its addresses.")
            }
            if otherOffice {
                Toggle("Use this address", isOn: $confirmed)
            }
            if target == nil {
                TextField("Name (Office computer)", text: $officeName)
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label {
            Text(text).font(.caption)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.waiting)
        }
    }

    private func parse() {
        confirmed = false
        error = nil
        do {
            link = try PairLink.parse(text)
            linkError = nil
        } catch {
            link = nil
            linkError = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : readable(error)
        }
    }

    private func start() {
        guard let link else { return }
        let target = target
        let name = officeName.trimmingCharacters(in: .whitespaces)
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let result = try await pair(link: link, name: deviceName)
                try app.completePairing(link, result, existing: target, name: name.isEmpty ? "Office computer" : name)
                dismiss()
            } catch {
                self.error = readable(error)
            }
        }
    }
}

/// The local copy of conversations (docs/conversation-history.md): its size, and clearing it.
private struct SavedConversationsSection: View {
    @Environment(AppState.self) private var app
    @State private var size: Int64?
    @State private var clearing = false

    var body: some View {
        Section {
            LabeledContent("Space used", value: size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
            Button("Clear local copy", role: .destructive) {
                clearing = true
                Task {
                    await app.chat.clearSaved()
                    size = await app.chat.savedSize()
                    clearing = false
                }
            }
            .disabled(clearing || size == 0)
        } header: {
            Text("Saved conversations")
        } footer: {
            Text("Conversations you open are saved on this device, so they show at once and can be read while the office computer is unreachable. Up to 500 MB; the least recently opened are removed first.")
        }
        .task { size = await app.chat.savedSize() }
    }
}
