import AppKit
import Foundation
import UserNotifications

/// One-time, fail-silent "Happy New Year 2027!" local notification for macOS.
/// Checks local system date/time on launch; if Jan 1–7, 2027 and not yet sent,
/// posts a dismissible notification that opens Buy Me a Coffee when clicked.
public final class NewYearGreetingNotifier {
    public static let shared = NewYearGreetingNotifier()
    public static let notificationIdentifier = "mooziac_new_year_2027"
    public static let coffeeURL = URL(string: "https://buymeacoffee.com/shirkeharsh")!
    private let sentKey = "Mooziac_newYear2027NotifSent"

    private init() {}

    public func maybeSend() {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day], from: Date())
        guard comps.year == 2027, comps.month == 1, let day = comps.day, (1...7).contains(day) else { return }
        guard !UserDefaults.standard.bool(forKey: sentKey) else { return }

        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { [weak self] settings in
            guard let self else { return }
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "Happy New Year 2027! 🎉"
            content.body = "Wishing you a year full of great music from Mooziac. Click to buy us a coffee!"
            content.userInfo = ["openURL": Self.coffeeURL.absoluteString]
            let request = UNNotificationRequest(identifier: Self.notificationIdentifier, content: content, trigger: nil)
            center.add(request) { error in
                if error == nil {
                    UserDefaults.standard.set(true, forKey: self.sentKey)
                }
            }
        }
    }
}
