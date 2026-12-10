import SwiftUI

/// Shows what the app sends to Cider and what comes back, to find out why a connection fails
struct DiagnosticsView: View {
    @ObservedObject private var manager: DeviceManager = .shared
    @ObservedObject private var log: RequestLog = .shared

    @State private var selectedID: UUID?
    @State private var probes: [Probe] = []
    @State private var isRunning: Bool = false
    @AppStorage(Network.hostOverrideKey) private var hostOverride: Bool = false
    @AppStorage(Network.portOverrideKey) private var port: Int = 10767
    @State private var portText: String = ""
    @FocusState private var portFocused: Bool

    struct Probe: Identifiable {
        let id = UUID()
        let label: String
        let url: String
        var status: Int?
        var milliseconds: Int = 0
        var detail: String = ""
    }

    private var device: Device? {
        manager.devices.first { $0.id == selectedID } ?? manager.devices.first
    }

    var body: some View {
        List {
            if manager.devices.isEmpty {
                ContentUnavailableView("No computers added", systemImage: "desktopcomputer")
            }

            if manager.devices.count > 1 {
                Picker("Computer", selection: Binding(get: { device?.id }, set: { selectedID = $0 })) {
                    ForEach(manager.devices) { Text($0.friendlyName).tag(Optional($0.id)) }
                }
            }

            if let device {
                Section("Saved Details") {
                    row("Name", device.friendlyName)
                    row("Address", device.fullAddress)
                    row("Port in use", String(Network.port))
                    row("Connection", String(describing: device.connectionMethod))
                    row("Cider version saved", device.version)
                    row("API the app uses", device.useV2 ? "v2" : "v1")
                    row("Token", masked(device.token))
                    row("Marked online", device.isActive ? "Yes" : "No")
                    row("Sends as 127.0.0.1", hostOverride ? "Yes" : "No")
                }

                Section {
                    HStack {
                        Text("Port")
                        Spacer()
                        // Saves on every keystroke. The number pad has no Return key,
                        // so a field that only saves on Return would never keep the value.
                        TextField("10767", text: $portText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 100)
                            .focused($portFocused)
                            .onChange(of: portText) { _, new in
                                let digits = new.filter(\.isNumber)
                                if digits != new { portText = digits; return }
                                if let value = Int(digits), (1...65535).contains(value) { port = value }
                            }
                    }
                    Button("Use Cider's Port (10767)") { setPort(10767) }
                        .disabled(port == 10767)
                    Button("Use 10768") { setPort(10768) }
                        .disabled(port == 10768)
                    Button("Use 10770") { setPort(10770) }
                        .disabled(port == 10770)
                } header: {
                    Text("Port")
                } footer: {
                    Text("Cider uses 10767. Change this only if you forward another port on the PC to it, for example 10768. Widgets and Siri still use 10767.")
                }

                Section {
                    Toggle("Send as 127.0.0.1", isOn: $hostOverride)
                } header: {
                    Text("Host Name")
                } footer: {
                    Text("Addresses every request to 127.0.0.1:10767 instead of the PC's network address, for a PC that only accepts that name. It doesn't change where requests come from, and it doesn't help if nothing is listening on the network address. Live playback updates may not use it.")
                }

                Section {
                    Button {
                        Task { await runChecks(device) }
                    } label: {
                        HStack {
                            Label("Run Checks", systemImage: "play.fill")
                            if isRunning { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isRunning)

                    ForEach(probes) { probe in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Image(systemName: icon(probe.status))
                                    .foregroundStyle(color(probe.status))
                                Text(probe.label).font(.subheadline.bold())
                                Spacer()
                                Text(probe.status.map(String.init) ?? "No reply")
                                    .font(.caption.monospaced())
                                Text("\(probe.milliseconds) ms").font(.caption).foregroundStyle(.secondary)
                            }
                            Text(probe.url).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            if !probe.detail.isEmpty {
                                Text(probe.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(4)
                            }
                        }
                        .textSelection(.enabled)
                    }
                } header: {
                    Text("Checks")
                } footer: {
                    Text("A reply of 401 or 403 means Cider is reachable but not accepting the token. No reply means the phone can't reach the address or port at all.")
                }
            }

            Section {
                if log.entries.isEmpty {
                    Text("Nothing sent yet").foregroundStyle(.secondary)
                }
                ForEach(log.entries) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Image(systemName: icon(entry.status))
                                .foregroundStyle(color(entry.status))
                            Text("\(entry.method) \(entry.status.map(String.init) ?? "No reply")")
                                .font(.caption.monospaced().bold())
                            Spacer()
                            Text("\(entry.milliseconds) ms · \(entry.date.formatted(date: .omitted, time: .standard))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(entry.url).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        if !entry.detail.isEmpty {
                            Text(entry.detail).font(.caption2).foregroundStyle(entry.succeeded ? Color.secondary : Color.red).lineLimit(4)
                        }
                    }
                    .textSelection(.enabled)
                }
            } header: {
                Text("Recent Requests")
            }
        }
        .navigationTitle("Connection Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { portText = String(port) }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { portFocused = false }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { UIPasteboard.general.string = report() } label: {
                        Label("Copy Report", systemImage: "doc.on.doc")
                    }
                    Button(role: .destructive) { log.clear() } label: {
                        Label("Clear Log", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }

    private func setPort(_ value: Int) {
        port = value
        portText = String(value)
        portFocused = false
    }

    // MARK: Checks

    @MainActor
    private func runChecks(_ device: Device) async {
        isRunning = true
        defer { isRunning = false }

        let base = device.fullAddress
        let targets: [(String, String, Bool)] = [
            ("Server (no token)", "\(base)/", false),
            ("v1 active", "\(base)/api/v1/playback/active", true),
            ("v1 active (no token)", "\(base)/api/v1/playback/active", false),
            ("v1 now playing", "\(base)/api/v1/playback/now-playing", true),
            ("v1 is playing", "\(base)/api/v1/playback/is-playing", true),
            ("v2 client info", "\(base)/api/v2/client/info", true),
            ("v2 client info (no token)", "\(base)/api/v2/client/info", false),
            ("v2 playback", "\(base)/api/v2/playback", true),
        ]

        probes = targets.map { Probe(label: $0.0, url: $0.1) }

        for (index, target) in targets.enumerated() {
            guard let url = URL(string: target.1) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 5
            if target.2 { request.addValue(device.token, forHTTPHeaderField: "apptoken") }
            Network.applyHostOverride(&request)

            let started = Date()
            var result = probes[index]
            do {
                let (data, response) = try await Network.apiSession.data(for: request)
                result.status = (response as? HTTPURLResponse)?.statusCode
                result.detail = RequestLog.snippet(data)
            } catch {
                result.detail = RequestLog.describe(error)
            }
            result.milliseconds = Int(Date().timeIntervalSince(started) * 1000)
            probes[index] = result
        }
    }

    // MARK: Helpers

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
    }

    /// Enough to compare with Cider's settings without showing the whole token
    private func masked(_ token: String) -> String {
        token.isEmpty ? "None saved" : "\(token.prefix(4))… (\(token.count) characters)"
    }

    private func icon(_ status: Int?) -> String {
        guard let status else { return "xmark.octagon.fill" }
        return (200...299).contains(status) ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
    }

    private func color(_ status: Int?) -> Color {
        guard let status else { return .red }
        return (200...299).contains(status) ? .green : .orange
    }

    private func report() -> String {
        var lines = ["Squirkle Connect diagnostics"]
        if let device {
            lines += [
                "Address: \(device.fullAddress)",
                "Connection: \(device.connectionMethod)",
                "Cider version saved: \(device.version)",
                "API used: \(device.useV2 ? "v2" : "v1")",
                "Token: \(masked(device.token))",
                "Marked online: \(device.isActive)",
            ]
        }
        lines.append("\nChecks:")
        for probe in probes {
            lines.append("\(probe.label): \(probe.status.map(String.init) ?? "no reply") (\(probe.milliseconds) ms) \(probe.url) \(probe.detail)")
        }
        lines.append("\nRecent requests:")
        for entry in log.entries.prefix(30) {
            lines.append("\(entry.method) \(entry.status.map(String.init) ?? "no reply") (\(entry.milliseconds) ms) \(entry.url) \(entry.detail)")
        }
        return lines.joined(separator: "\n")
    }
}
