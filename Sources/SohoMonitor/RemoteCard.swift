import SohoMonitorCore
import SwiftUI

// What the cards of the LAN services (NAS, UniFi) say about their connection, the same way for both.

/// The connection's line under the data, or in its place: loading, stale, unreachable or failed, with the certificate
/// presented when it was refused. Nothing for current data, nor for a missing or refused secret (each card has its
/// own way to fix it).
struct RemoteStatusLines<Value: Sendable>: View {
    var state: RemoteState<Value>
    var host: String
    var tlsFailure: TLSFailure?
    /// What to check before pinning the certificate presented; nil: the NAS's advice (`FingerprintRow`).
    var pinAdvice: String?
    var now: Date
    /// Room above the stale line when it follows pills.
    var clearance: CGFloat = 0

    var body: some View {
        switch state {
        case .ok, .refreshing, .authFailed, .needsSetup:
            EmptyView()
        case .loading:
            StatusLine(text: "Connecting to \(host)…", level: .normal)
        case .stale(_, let since, let reason):
            StatusLine(text: "Data from \(RelativeAge.string(from: since, now: now)): \(reason)", level: .warning)
                .padding(.top, clearance)
            fingerprint
        case .unreachable(let since, let reason):
            StatusLine(
                text: "Unreachable: \(reason) (first failure \(RelativeAge.string(from: since, now: now)))",
                level: .warning)
        case .failed(let message):
            // The fingerprint is in the row below (with its copy button), not twice.
            let text = if case .certificateMismatch = tlsFailure { "Pinned certificate changed" } else { message }
            StatusLine(text: text.capitalizedFirst, level: .critical)
            fingerprint
        }
    }

    @ViewBuilder private var fingerprint: some View {
        if let presented = tlsFailure?.presented {
            if let pinAdvice {
                FingerprintRow(fingerprint: presented, advice: pinAdvice)
            } else {
                FingerprintRow(fingerprint: presented)
            }
        }
    }
}

/// The card's permanent warning about how the certificate is trusted, if any.
struct TLSWarningLabel: View {
    var policy: TLSPolicy
    var trust: TLSTrustState?

    var body: some View {
        if let warning = TLSWarning.text(policy: policy, trust: trust) {
            Label(warning, systemImage: "exclamationmark.shield")
                .font(CardFont.caption)
                .foregroundStyle(CardColor.warning)
                .lineLimit(2)
        }
    }
}

extension View {
    /// Data that is not current is dimmed; VoiceOver reads its age. `since`: `RemoteState.data`.
    @ViewBuilder func dimmed(since: Date?, now: Date) -> some View {
        if let since {
            opacity(0.5).accessibilityHint("Data from \(RelativeAge.string(from: since, now: now))")
        } else {
            self
        }
    }
}
