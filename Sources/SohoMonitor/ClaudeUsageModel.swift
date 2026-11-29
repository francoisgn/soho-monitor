import Foundation
import Observation
import SohoMonitorCore

/// State of the Claude card: one `ClaudeAccountState` per configured profile, mirrored from a `ClaudeRefresher`
/// (tested in the core). Refreshes only while the desktop panel is on screen (`PanelDemand`), every
/// `refresh_minutes`, one profile at a time; coming back on screen refreshes what is due at once.
@MainActor @Observable
final class ClaudeUsageModel {
    private(set) var config = ClaudeConfig.disabled
    private(set) var states: [ClaudeAccount: ClaudeAccountState] = [:]
    private(set) var isRefreshing = false

    @ObservationIgnored private let refresher: ClaudeRefresher<ContinuousClock>
    @ObservationIgnored private var observeTask: Task<Void, Never>?
    /// Demand and configuration changes reach the refresher in the order they happened (actor calls).
    @ObservationIgnored private var chain: Task<Void, Never>?

    init() {
        let helper = ClaudeHelper()
        refresher = ClaudeRefresher(clock: ContinuousClock(), fetch: { await helper.fetch($0) })
        let refresher = refresher
        observeTask = Task { [weak self] in
            for await snapshot in await refresher.updates() {
                guard let self else { return }
                self.states = snapshot.states
                self.isRefreshing = snapshot.isRefreshing
            }
        }
    }

    var isEnabled: Bool { config.isEnabled }

    func state(of account: ClaudeAccount) -> ClaudeAccountState {
        states[account] ?? ClaudeAccountState()
    }

    /// A new configuration: the helper in flight is cancelled, removed profiles are forgotten, new ones are due.
    func apply(_ config: ClaudeConfig) {
        guard config != self.config else { return }
        self.config = config
        // At once, so the card never shows a removed profile until the refresher answers.
        states = ClaudeRefreshPlan.retained(states, for: config)
        enqueue { await $0.apply(config) }
    }

    func setDemand(_ demand: PanelDemand) {
        enqueue { await $0.setDemand(demand) }
    }

    private func enqueue(_ change: @escaping @Sendable (ClaudeRefresher<ContinuousClock>) async -> Void) {
        let previous = chain
        let refresher = refresher
        chain = Task {
            await previous?.value
            await change(refresher)
        }
    }
}

/// Runs the helper for one profile: looks `node` and `claude` up once, again at the next refresh while one of them
/// is missing (installed later). An actor, off the main actor.
private actor ClaudeHelper {
    private var tools: ClaudeTools?

    func fetch(_ account: ClaudeAccount) async -> Result<ClaudeUsage, ClaudeUsageProblem> {
        let environment = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        if tools?.node == nil || tools?.claude == nil {
            tools = await Task.detached(priority: .background) {
                await ClaudeTools.resolve(runner: ProcessRunner(), environment: environment, home: home)
            }.value
        }
        let script = Bundle.main.url(forResource: "usage", withExtension: "mjs", subdirectory: "claude-usage")
        let provider = ClaudeUsageProvider(
            runner: ProcessRunner(), tools: tools ?? ClaudeTools(node: nil, claude: nil, searchPath: []),
            helperScript: script?.path, baseEnvironment: environment, home: home)
        return await provider.fetch(account)
    }
}
