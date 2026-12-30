import AppKit

/// Tells when the menu bar menu opens. A menu-style `MenuBarExtra` has no open event of its own, and `onAppear` of
/// its content also fires when SwiftUI builds the items with the menu closed (checked on macOS 27.2, #122). AppKit
/// posts `NSMenu.didBeginTrackingNotification` for each menu the user opens, with that menu as its object.
@MainActor
final class MenuOpening: NSObject {
    /// Title of the item that only the menu bar menu has: it tells this menu from the app's others (context menu of
    /// the password field…). The menu content uses this constant, so the two cannot drift apart.
    static let rescanTitle = "Rescan Now"

    private var onOpen: (() -> Void)?

    /// Calls `onOpen` just after each opening, with the menu already on screen.
    func observe(_ onOpen: @escaping () -> Void) {
        let first = self.onOpen == nil
        self.onOpen = onOpen
        guard first else { return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(menuDidBeginTracking), name: NSMenu.didBeginTrackingNotification, object: nil)
    }

    @objc private func menuDidBeginTracking(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu else { return }
        // Not read here: SwiftUI fills the menu after this notification, so at the first opening it is still empty
        // (seen in the bundled app). The main queue also runs while a menu is tracked: the menu is open by then.
        Task {
            guard menu.items.contains(where: { $0.title == Self.rescanTitle }) else { return }
            onOpen?()
        }
    }
}
