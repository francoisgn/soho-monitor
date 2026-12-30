import SohoMonitorCore
import SwiftUI

/// The cards of the desktop panel, stacked from the top: CPU and memory, network, disk, then the cards of the enabled modules.
struct PanelStack: View {
    let model: AppModel
    let system: SystemModel
    let onDrag: @MainActor (DesktopPanelController.DragPhase) -> Void
    let onResetPosition: @MainActor () -> Void

    var body: some View {
        // Each card keeps its shadow margin around its glass: overlap those margins.
        VStack(spacing: -PanelMetrics.shadowMargin) {
            SystemCards(model: system)
                .frame(width: PanelMetrics.outerWidth)
            NetworkCard(card: system.networkCard)
                .frame(width: PanelMetrics.outerWidth)
            DiskCard(model: model)
            if model.claude.isEnabled {
                ClaudeCard(model: model.claude)
            }
            if model.synology.isEnabled {
                SynologyCard(model: model.synology)
                    .frame(width: PanelMetrics.outerWidth)
            }
            if model.unifi.isEnabled {
                UniFiCard(model: model.unifi)
                    .frame(width: PanelMetrics.outerWidth)
            }
        }
        .environment(\.tileOpacity, model.tileOpacity)
        .environment(\.panelActions, PanelActions(onDrag: onDrag, onResetPosition: onResetPosition))
    }
}
