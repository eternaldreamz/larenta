import CryptoKit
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

    private var refreshingSounds = false

    @MainActor func refreshSoundsIfEnabled() {
        guard configured, defaults.bool(forKey: "pushEnabled"), !refreshingSounds else { return }
        refreshingSounds = true
        Task {
            defer { refreshingSounds = false }
            let configuredHost = Bundle.main.object(forInfoDictionaryKey: "LarentaDefaultHost") as? String
            let host = GameOrigin.select(defaultHost: configuredHost)
            guard let base = URL(string: "https://\(host)/api/push/"),
                  let (manifest, response) = try? await URLSession.shared.data(from: base.appendingPathComponent("sounds")),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let ids = try? JSONDecoder().decode([String].self, from: manifest),
                  let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return }
            let directory = library.appendingPathComponent("Sounds", isDirectory: true)
            do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
            catch { return }
            for id in ids.prefix(32) {
                guard id.utf8.count == 64, id.allSatisfy({ "0123456789abcdef".contains($0) }) else { continue }
                let destination = directory.appendingPathComponent(id + ".wav")
                guard !FileManager.default.fileExists(atPath: destination.path),
                      let (wav, response) = try? await URLSession.shared.data(from: base.appendingPathComponent("sound/" + id)),
                      (response as? HTTPURLResponse)?.statusCode == 200, wav.count <= 256 * 1024,
                      SHA256.hash(data: wav).map({ String(format: "%02x", $0) }).joined() == id else { continue }
                try? wav.write(to: destination, options: .atomic)
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.content.sound == nil ? [] : [.sound])
    }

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
        refreshSoundsIfEnabled()
        changed?()
        return allowed
    }
}
