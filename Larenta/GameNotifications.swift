import FirebaseCore
import FirebaseMessaging
import UIKit
import UserNotifications

final class GameNotifications: NSObject, MessagingDelegate, UNUserNotificationCenterDelegate {
    static let shared = GameNotifications()
    var changed: (() -> Void)?
    private let defaults = UserDefaults.standard
    private(set) var token = ""
    private(set) var configured = false

    func configure() {
        guard let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
              let plist = NSDictionary(contentsOfFile: path), plist["BUNDLE_ID"] as? String == Bundle.main.bundleIdentifier,
              let options = FirebaseOptions(contentsOfFile: path) else { return }
        FirebaseApp.configure(options: options)
        configured = true
        Messaging.messaging().delegate = self
        UNUserNotificationCenter.current().delegate = self
        if defaults.bool(forKey: "pushEnabled") { UIApplication.shared.registerForRemoteNotifications() }
    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        DispatchQueue.main.async { self.token = fcmToken ?? ""; self.changed?() }
    }

    func receivedAPNsToken(_ token: Data) {
        guard configured else { return }
        Messaging.messaging().apnsToken = token
        Messaging.messaging().token { value, _ in
            if let value { DispatchQueue.main.async { self.token = value; self.changed?() } }
        }
    }

    @MainActor func status() async -> [String: Any] {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let allowed = [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
        let installation = defaults.string(forKey: "pushInstallation") ?? UUID().uuidString
        defaults.set(installation, forKey: "pushInstallation")
        return ["installation": installation, "token": token, "enabled": allowed && defaults.bool(forKey: "pushEnabled"),
                "offers": defaults.bool(forKey: "pushOffers"), "configured": configured]
    }

    @MainActor func setEnabled(_ enabled: Bool, offers: Bool) async throws -> Bool {
        guard configured else { return false }
        var allowed = false
        if enabled {
            allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            if allowed { UIApplication.shared.registerForRemoteNotifications() }
        }
        defaults.set(enabled && allowed, forKey: "pushEnabled")
        defaults.set(enabled && allowed && offers, forKey: "pushOffers")
        changed?()
        return allowed
    }
}
