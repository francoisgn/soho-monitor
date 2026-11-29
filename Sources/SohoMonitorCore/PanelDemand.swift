import Foundation

/// What the desktop panel asks of the modules that work for it (live sampling, Claude, NAS), from the menu toggle and
/// the panel's on-screen state. One signal for every module, so that a panel nobody can see costs nothing.
public enum PanelDemand: Sendable, Equatable {
    /// Hidden from the menu: stop. A module whose work in flight can be cancelled cancels it (the Claude helper); the
    /// NAS lets a cycle in flight finish, as it always has (`RemotePoller.release`).
    case off
    /// Shown, but nobody can see it: fully covered by other windows, screen locked, display asleep (AppKit then
    /// reports the window as occluded). Nothing new starts; work in flight finishes and its result is kept, so that
    /// a window dragged across the panel never kills a request.
    case offScreen
    /// Shown and at least partly visible: work, and refresh at once what is due.
    case onScreen

    /// `shown`: the menu toggle. `visible`: the window is ordered in and not fully occluded.
    public init(shown: Bool, visible: Bool) {
        self = !shown ? .off : visible ? .onScreen : .offScreen
    }

    /// New work (a refresh, a cycle, a sample) may start.
    public var startsWork: Bool { self == .onScreen }

    /// Work in flight should be cancelled rather than left to finish (where the module can cancel it).
    public var cancelsWorkInFlight: Bool { self == .off }
}
