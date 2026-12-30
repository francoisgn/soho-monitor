import SohoMonitorCore
import SwiftUI

/// The UniFi card: header with the console's host, then one block per section of the snapshot (Internet access,
/// devices, clients), or the reason why there is no data.
struct UniFiCard: View {
    let model: UniFiModel

    var body: some View {
        if let config = model.config {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                UniFiCardContent(
                    config: config, state: model.state, tlsFailure: model.tlsFailure, trust: model.lastTrust,
                    now: context.date, onCheckKey: model.checkKeyAgain)
            }
        }
    }
}

struct UniFiCardContent: View {
    var config: UniFiConfig
    var state: RemoteState<UniFiSnapshot>
    var tlsFailure: TLSFailure?
    var trust: TLSTrustState?
    var now: Date
    var onCheckKey: () -> Void = {}

    private enum Compact {
        static let spacing: CGFloat = 7
        static let padding = EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
    }

    var body: some View {
        GlassCard(
            sheen: CardColor.sheen(CardColor.unifi), spacing: Compact.spacing, padding: Compact.padding,
            squareHandle: true
        ) {
            MetricHeader(
                symbol: "wifi.router", title: "UniFi", subtitle: config.host, figure: hasData ? "" : "—",
                tint: CardColor.unifi, compact: true)
            switch state {
            case .ok(let snapshot, _):
                sections(snapshot)
            case .stale(let snapshot, let since, let reason):
                sections(snapshot).opacity(0.5)
                StatusLine(
                    text: "Data from \(RelativeAge.string(from: since, now: now)): \(reason)", level: .warning)
                fingerprint
            case .loading:
                StatusLine(text: "Connecting to \(config.host)…", level: .normal)
            case .unreachable(let since, let reason):
                StatusLine(
                    text: "Unreachable: \(reason) (first failure \(RelativeAge.string(from: since, now: now)))",
                    level: .warning)
            case .failed(let message):
                // The fingerprint is in the row below (with its copy button), not twice.
                let text = if case .certificateMismatch = tlsFailure { "Pinned certificate changed" } else { message }
                StatusLine(text: text.capitalizedFirst, level: .critical)
                fingerprint
            case .authFailed(let message):
                keyLine("Check the API key: \(message)", level: .critical)
            case .needsSetup:
                keyLine(
                    "Needs setup: no API key in the Keychain (item \"\(config.keychainItem)\", see config/example.yaml)",
                    level: .normal)
            }
            if let warning = TLSWarning.text(policy: config.tls, trust: trust) {
                Label(warning, systemImage: "exclamationmark.shield")
                    .font(CardFont.caption)
                    .foregroundStyle(CardColor.warning)
                    .lineLimit(2)
            }
        }
    }

    private var hasData: Bool {
        switch state {
        case .ok, .stale: true
        default: false
        }
    }

    @ViewBuilder private func sections(_ snapshot: UniFiSnapshot) -> some View {
        InternetSection(section: snapshot.internet)
        if let devices = snapshot.devices { DevicesSection(devices: devices) }
        ClientsSection(section: snapshot.clients)
    }

    /// A refused certificate: what the console presented, to check before pinning it.
    @ViewBuilder private var fingerprint: some View {
        if let presented = tlsFailure?.presented {
            FingerprintRow(
                fingerprint: presented,
                advice: "Check that it is your console's certificate before putting it in unifi.tls.pin_sha256.")
        }
    }

    /// Polling is stopped until the key changes: the button reads it again.
    private func keyLine(_ text: String, level: MetricLevel) -> some View {
        HStack(spacing: 8) {
            StatusLine(text: text, level: level)
            Spacer(minLength: 4)
            Button("Check Again", action: onCheckKey)
                .controlSize(.small)
                .help("Read the key from the Keychain again (macOS may ask to allow access: Always Allow)")
        }
    }
}

/// The Internet access: one pill and one history line per direction. Hidden when the site has no gateway.
private struct InternetSection: View {
    var section: RemoteSection<UniFiInternet>

    var body: some View {
        switch section {
        case .off, .absent:
            EmptyView()
        case .unavailable(let reason):
            title
            StatusLine(text: reason.capitalizedFirst, level: .critical)
        case .value(let internet):
            title
            if let pill = internet.gatewayPill {
                InfoPill(pill, accent: CardColor.unifi).padding(.top, 1)
            } else if internet.download == nil, internet.upload == nil {
                StatusLine(text: "The gateway reports no throughput", level: .normal)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    if let download = internet.download { ThroughputColumn(throughput: download, direction: .download) }
                    if let upload = internet.upload { ThroughputColumn(throughput: upload, direction: .upload) }
                }
            }
        }
    }

    private var title: some View {
        Text("Internet").font(CardFont.label).foregroundStyle(.secondary)
    }
}

private struct ThroughputColumn: View {
    var throughput: UniFiThroughput
    var direction: UniFiThroughput.Direction

    var body: some View {
        VStack(alignment: .leading, spacing: PillRow.textClearance) {
            InfoPill(throughput.pill(direction), accent: CardColor.unifi)
            Sparkline(
                values: throughput.history, domain: .fromZero, capacity: UniFiFetcher.defaultHistoryCapacity,
                tint: CardColor.unifi, height: 22)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The devices: counts, then one line each, problems first.
private struct DevicesSection: View {
    var devices: UniFiDevices

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Devices").font(CardFont.label).foregroundStyle(.secondary)
            if devices.isEmpty {
                StatusLine(text: "No devices", level: .normal)
            } else {
                PillRow(pills: devices.pills.map { InfoPill($0, accent: CardColor.unifi) })
                    .padding(.vertical, PillRow.textClearance)
                ForEach(Array(devices.visibleRows.enumerated()), id: \.offset) { _, row in
                    DeviceLine(row: row)
                }
            }
            ForEach(notes, id: \.self) { note in
                Text(note).font(CardFont.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    private var notes: [String] {
        [devices.hiddenText, devices.truncationText, devices.pendingNotice, devices.uptimeNotice].compactMap(\.self)
    }
}

/// A dot, the name and model, a mark for a firmware update, then the uptime or the state.
private struct DeviceLine: View {
    var row: UniFiDeviceRow

    var body: some View {
        HStack(spacing: 5) {
            StatusDot(size: 7, color: CardColor.tint(row.level, accent: CardColor.healthy))
            Text(row.name).font(CardFont.caption).lineLimit(1).truncationMode(.middle)
            if let model = row.model {
                Text(model).font(CardFont.caption).foregroundStyle(.tertiary).lineLimit(1)
            }
            Spacer(minLength: 6)
            if row.firmwareUpdatable == true {
                Image(systemName: "arrow.up.circle.fill").font(CardFont.caption).foregroundStyle(CardColor.caution)
            }
            Text(row.statusText)
                .figureStyle(
                    row.level == .normal
                        ? AnyShapeStyle(.secondary) : AnyShapeStyle(CardColor.tint(row.level, accent: .secondary))
                )
                .lineLimit(1)
                .fixedSize()
        }
        .help(row.detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.detail)
    }
}

/// The connected clients: counts and the history of their total, never who they are.
private struct ClientsSection: View {
    var section: RemoteSection<UniFiClients>

    var body: some View {
        switch section {
        case .off, .absent:
            EmptyView()
        case .unavailable(let reason):
            title
            StatusLine(text: reason.capitalizedFirst, level: .critical)
        case .value(let clients):
            VStack(alignment: .leading, spacing: 4) {
                title
                PillRow(pills: clients.pills.map { InfoPill($0, accent: CardColor.unifi) })
                    .padding(.vertical, PillRow.textClearance)
                Sparkline(
                    values: clients.history, domain: .fromZero, capacity: UniFiFetcher.defaultHistoryCapacity,
                    tint: CardColor.unifi, height: 22)
                if let note = clients.note {
                    Text(note).font(CardFont.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
    }

    private var title: some View {
        Text("Clients").font(CardFont.label).foregroundStyle(.secondary)
    }
}

// MARK: - Previews (made-up values: never a real console's)

@MainActor
private enum UniFiPreview {
    static let config = UniFiConfig(host: "console.example.test")
    static let presented = CertificateFingerprint(sha256Of: Data("new".utf8))

    static func throughput(_ base: Double, _ swing: Double, phase: Double = 0) -> UniFiThroughput {
        let history = (0..<90).map { (index: Int) -> Double in
            let x = Double(index) + phase
            let slow: Double = swing * sin(x / 9)
            let fast: Double = swing / 2 * sin(x / 2.3)
            return max(0, base + slow + fast)
        }
        return UniFiThroughput(bitsPerSecond: history.last ?? base, history: history)
    }

    static let devices = UniFiDevices(
        adopted: [
            UniFiDeviceRow(name: "Gateway", model: "GW-TEST", state: "ONLINE", uptimeSeconds: 1_234_800),
            UniFiDeviceRow(name: "Garage AP", model: "AP-TEST", state: "OFFLINE", firmwareUpdatable: true),
            UniFiDeviceRow(name: "Office Switch", model: "SW-TEST", state: "UPDATING"),
            UniFiDeviceRow(name: "Old Switch", model: "SW-TEST", state: "SOME_NEW_STATE"),
        ], total: 4, pending: [UniFiDeviceRow(name: "AP-NEW", model: nil, state: "PENDING_ADOPTION")])
    static let many = UniFiDevices(
        adopted: (1...12).map {
            UniFiDeviceRow(name: "Access Point \($0)", model: "AP-TEST", state: "ONLINE", uptimeSeconds: 93_784)
        }, total: 40, pendingNotice: "Pending adoption: no permission (HTTP 403)",
        uptimeNotice: "Uptime: no permission (HTTP 403)")

    static func clients(wired: Int, wireless: Int, total: Int? = nil) -> UniFiClients {
        let types = Array(repeating: "WIRED", count: wired) + Array(repeating: "WIRELESS", count: wireless)
        var clients = UniFiClients(types: types, total: total ?? types.count)
        clients.history = (0..<90).map { Double(clients.total) + (2 * sin(Double($0) / 7)).rounded() }
        return clients
    }

    static let online = UniFiSnapshot(
        internet: .value(
            UniFiInternet(
                gatewayState: "ONLINE", download: throughput(48_000_000, 30_000_000),
                upload: throughput(6_000_000, 3_000_000, phase: 40))),
        devices: devices, clients: .value(clients(wired: 3, wireless: 5)), trust: .trusted)
    static let offline = UniFiSnapshot(
        internet: .value(UniFiInternet(gatewayState: "OFFLINE", download: nil, upload: nil)), trust: .trusted)
    static let silent = UniFiSnapshot(
        internet: .value(UniFiInternet(gatewayState: "ONLINE", download: nil, upload: nil)), trust: .trusted)
    static let refused = UniFiSnapshot(
        internet: .unavailable(UniFiError.authFailed(status: 403).message), trust: .trusted)

    static func card(_ state: RemoteState<UniFiSnapshot>, tlsFailure: TLSFailure? = nil) -> some View {
        UniFiCardContent(config: config, state: state, tlsFailure: tlsFailure, trust: .trusted, now: .now)
            .frame(width: PanelMetrics.outerWidth)
    }
}

#Preview("UniFi · data") {
    VStack(spacing: 0) {
        UniFiPreview.card(.ok(UniFiPreview.online, at: .now))
        UniFiPreview.card(.ok(UniFiPreview.offline, at: .now))
        UniFiPreview.card(.ok(UniFiPreview.silent, at: .now))
        UniFiPreview.card(.ok(UniFiPreview.refused, at: .now))
        UniFiPreview.card(
            .ok(
                UniFiSnapshot(clients: .value(UniFiPreview.clients(wired: 700, wireless: 1300, total: 2400))), at: .now)
        )
        UniFiPreview.card(.ok(UniFiSnapshot(internet: .absent, devices: UniFiPreview.many), at: .now))
        UniFiPreview.card(.ok(UniFiSnapshot(devices: UniFiDevices(adopted: [], total: 0)), at: .now))
    }
    .padding()
}
#Preview("UniFi · states") {
    VStack(spacing: 0) {
        UniFiPreview.card(.loading)
        UniFiPreview.card(.stale(UniFiPreview.online, since: .now.addingTimeInterval(-300), reason: "timed out"))
        UniFiPreview.card(.unreachable(since: .now.addingTimeInterval(-120), reason: "no network"))
        UniFiPreview.card(
            .failed(TLSFailure.certificateMismatch(presented: UniFiPreview.presented).message),
            tlsFailure: .certificateMismatch(presented: UniFiPreview.presented))
        UniFiPreview.card(.authFailed(UniFiError.authFailed(status: 401).message))
        UniFiPreview.card(.needsSetup)
    }
    .padding()
}
