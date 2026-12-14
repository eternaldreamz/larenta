import Foundation

// Compile the actual GameAppEvents implementation with local spies only.
// No device identifier, real SDK, user, network request or ad conversion.
enum ATTrackingManager {
    enum Status { case authorized, denied, restricted, notDetermined }
    static var trackingAuthorizationStatus: Status = .notDetermined
    static var prompts = 0
    static func requestTrackingAuthorization(_ completion: @escaping (Status) -> Void) { prompts += 1 }
}
class UIApplication {
    enum State { case active, inactive }
    static let shared = UIApplication()
    var applicationState: State = .active
}
class Bundle {
    static let main = Bundle()
    var token = "local-test"
    func object(forInfoDictionaryKey key: String) -> Any? { key == "FacebookClientToken" ? token : nil }
}
class Settings {
    static let shared = Settings()
    var isAdvertiserIDCollectionEnabled = false
    var isAdvertiserTrackingEnabled = false
    var isAutoLogAppEventsEnabled = true
}
class ApplicationDelegate {
    static let shared = ApplicationDelegate()
    var launches = 0
    func application(_ app: UIApplication, didFinishLaunchingWithOptions options: Any?) -> Bool {
        launches += 1
        return true
    }
}
enum StoreKit {
    struct Transaction {
        enum Environment { case production, sandbox }
        struct Currency { let identifier: String }
        let productID: String
        let environment: Environment
        var price: Decimal? = Decimal(99) / 100
        var currency: Currency? = Currency(identifier: "EUR")
    }
}
class AppEvents {
    struct Name {
        let value: String
        init(_ value: String) { self.value = value }
        static let completedRegistration = Name("registration")
        static let viewedContent = Name("view")
    }
    enum ParameterName { case contentID, contentType }
    static let shared = AppEvents()
    var events = [String]()
    func activateApp() { events.append("activate") }
    func logEvent(_ name: Name, parameters: [ParameterName:Any] = [:]) {
        events.append(name.value)
        if name.value == "view" { precondition(parameters[.contentType] as? String == "ether_store") }
    }
    func logPurchase(amount: Double, currency: String, parameters: [ParameterName:Any]) {
        precondition(amount == 0.99 && currency == "EUR" && parameters[.contentID] as? String == "ether_20")
        events.append("purchase")
    }
}
