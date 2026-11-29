import UIKit

/// What the app icon's menu offers (Home Screen quick actions): capture in
/// the Inbox, or open a view on the Home tab.
enum QuickAction: String, CaseIterable {
    case capture
    case inbox
    case agenda
    case flagged

    init?(_ item: UIApplicationShortcutItem) {
        guard item.type.hasPrefix(QuickAction.prefix),
            let action = QuickAction(rawValue: String(item.type.dropFirst(QuickAction.prefix.count)))
        else { return nil }
        self = action
    }

    private static let prefix = "app.marskal.ios."

    var item: UIApplicationShortcutItem {
        let (title, symbol): (String, String) = switch self {
        case .capture: (String(localized: "Add to Inbox"), "tray.and.arrow.down")
        case .inbox: (String(localized: "Inbox"), ProjectsView.inboxSymbol)
        case .agenda: (String(localized: "Today"), "calendar")
        case .flagged: (String(localized: "Flagged"), FlaggedView.flagSymbol)
        }
        return UIApplicationShortcutItem(
            type: QuickAction.prefix + rawValue, localizedTitle: title, localizedSubtitle: nil,
            icon: UIApplicationShortcutIcon(systemImageName: symbol))
    }
}

/// Hands a quick action from UIKit to the app model, which may not exist
/// yet when one launches the app.
@MainActor
enum QuickActions {
    /// The action chosen and not yet carried out.
    static var pending: QuickAction?

    /// Offers the actions on the app icon while signed in, and none after.
    static func offer(_ signedIn: Bool) {
        UIApplication.shared.shortcutItems = signedIn ? QuickAction.allCases.map(\.item) : []
    }

    static func receive(_ item: UIApplicationShortcutItem) -> Bool {
        guard let action = QuickAction(item) else { return false }
        pending = action
        NotificationCenter.default.post(name: .marskalQuickAction, object: nil)
        return true
    }
}

extension Notification.Name {
    static let marskalQuickAction = Notification.Name("app.marskal.ios.quickAction")
}

/// Takes a quick action that launches the app. One chosen while it runs
/// goes to the scene delegate.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if let item = options.shortcutItem { _ = QuickActions.receive(item) }
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene, performActionFor item: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(QuickActions.receive(item))
    }
}
