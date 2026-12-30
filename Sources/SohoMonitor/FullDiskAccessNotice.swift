import SohoMonitorCore
import SwiftUI

/// The disk card's block after a scan that macOS refused some folders to: why it matters, the way to the Full Disk
/// Access pane, and a dismissal that lasts. Inline rather than a sheet: nothing interrupts at launch.
struct FullDiskAccessNotice: View {
    var adHoc: Bool
    var openFailed = false
    var onOpenSettings: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(FullDiskAccessText.title, systemImage: "lock.shield")
                .font(CardFont.label)
            ForEach(FullDiskAccessText.lines(adHoc: adHoc, openFailed: openFailed), id: \.self) { line in
                Text(line)
                    .font(CardFont.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button("Open Settings…", action: onOpenSettings)
                    .help("Open the Full Disk Access list; the disk is scanned again when you leave System Settings")
                Button("Dismiss", action: onDismiss)
                    .help("Hide this message; ⚠︎ stays on the groups concerned")
            }
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview("Certificate, ad hoc, link failed") {
    VStack(spacing: 24) {
        FullDiskAccessNotice(adHoc: false, onOpenSettings: {}, onDismiss: {})
        FullDiskAccessNotice(adHoc: true, onOpenSettings: {}, onDismiss: {})
        FullDiskAccessNotice(adHoc: false, openFailed: true, onOpenSettings: {}, onDismiss: {})
    }
    .frame(width: PanelMetrics.width - 36)
    .padding()
}
