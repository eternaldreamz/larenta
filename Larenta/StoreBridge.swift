import StoreKit
import WebKit
import UIKit

@MainActor
final class StoreBridge: NSObject, WKScriptMessageHandlerWithReply {
    private var deliveries: [String: Transaction] = [:]
    private var listener: Task<Void, Never>?
    private var checkoutOpen = false
    private var offers: [String: Product] = [:]
    weak var webView: WKWebView?
    var allowedHost: String?

    // App Review and TestFlight use sandbox purchases, including when testing
    // the submitted release binary. Choose one server before creating a session.
    private var installationHost: String?
    func resolveHost(_ configured: String?, open: @escaping @MainActor (String) -> Void) {
        #if LARENTA_PRODUCTION && !targetEnvironment(simulator)
        Task { [weak self] in
            guard let self else { return }
            if let result = try? await AppTransaction.shared,
               case .verified(let installation) = result {
                installationHost = installation.environment == .sandbox ? GameOrigin.staging : GameOrigin.live
            }
            if allowedHost == nil { open(installationHost ?? GameOrigin.live) }
        }
        // Keep gameplay available if the App Store is temporarily unreachable.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, allowedHost == nil else { return }
            open(GameOrigin.live)
        }
        #else
        open(GameOrigin.select(defaultHost: configured))
        #endif
    }

    func listen() {
        listener = Task { [weak self] in
            for await update in Transaction.updates {
                guard case .verified = update else { continue }
                self?.webView?.evaluateJavaScript("window.dispatchEvent(new Event('larenta-ios-recover'))", completionHandler: nil)
            }
        }
    }

    deinit { listener?.cancel() }

    private func evidence(_ result: VerificationResult<Transaction>, account: UUID) -> [String: String]? {
        guard case .verified(let transaction) = result,
              transaction.productType == .consumable, transaction.revocationDate == nil,
              transaction.appAccountToken == account else { return nil }
        let id = String(transaction.id)
        deliveries[id] = transaction
        return ["transactionId": id, "signedTransaction": result.jwsRepresentation]
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == "https",
              origin.host == allowedHost, [0,443].contains(origin.port),
              let data = message.body as? [String: Any], let method = data["method"] as? String else {
            replyHandler(nil, "Unavailable origin or request."); return
        }
        handle(method, data: data, replyHandler: replyHandler)
    }

    func handle(_ method: String, data: [String: Any], replyHandler: @escaping (Any?, String?) -> Void) {
        Task { @MainActor in
            var stage = method
            do {
                switch method {
                case "metaEvent":
                    if let name = data["name"] as? String { GameAppEvents.shared.gameplayEvent(name) }
                    replyHandler(true, nil)
                case "pushStatus":
                    replyHandler(await GameNotifications.shared.status(), nil)
                case "pushEnabled":
                    let allowed = try await GameNotifications.shared.setEnabled(data["enabled"] as? Bool == true,
                                                                               offers: data["offers"] as? Bool == true)
                    replyHandler(allowed, nil)
                case "products":
                    let ids = data["ids"] as? [String] ?? []
                    let products = try await Product.products(for: Array(ids.prefix(32)))
                    for id in ids { offers.removeValue(forKey: id) }
                    for product in products where product.type == .consumable {
                        offers[product.id] = product
                    }
                    replyHandler(products.filter { $0.type == .consumable }.map {
                        ["id": $0.id, "price": $0.displayPrice]
                    }, nil)
                case "purchase", "unfinished":
                    guard let raw = data["account"] as? String, let account = UUID(uuidString: raw) else {
                        replyHandler(nil, "Sign in to Larenta again."); return
                    }
                    if method == "unfinished" {
                        var pending: [[String: String]] = []
                        for await result in Transaction.unfinished {
                            if let entry = evidence(result, account: account) { pending.append(entry) }
                        }
                        replyHandler(pending, nil); return
                    }
                    guard !checkoutOpen else {
                        replyHandler(nil, "An Apple checkout is already open."); return
                    }
                    checkoutOpen = true
                    defer { checkoutOpen = false }
                    guard AppStore.canMakePayments else {
                        replyHandler(nil, "In-app purchases are restricted on this iPhone. Check Screen Time settings."); return
                    }
                    guard let id = data["id"] as? String, let product = offers[id] else {
                        replyHandler(nil, "Refresh App Store prices and tap the item again."); return
                    }
                    #if LARENTA_TESTFLIGHT
                    // This target only connects to Survive. The server verifies the
                    // signed sandbox transaction and account before granting anything.
                    guard allowedHost == GameOrigin.staging else {
                        replyHandler(nil, "Open the Survive TestFlight build to test purchases."); return
                    }
                    #elseif !DEBUG && !targetEnvironment(simulator)
                    stage = "installation"
                    if installationHost == nil {
                        guard case .verified(let installation) = try await AppTransaction.shared else {
                            replyHandler(nil, "Apple could not verify this installation. Try again."); return
                        }
                        installationHost = installation.environment == .sandbox ? GameOrigin.staging : GameOrigin.live
                    }
                    guard let installationHost, allowedHost == installationHost else {
                        replyHandler(nil, "This Apple purchase environment cannot buy Ether on this server. You can continue playing."); return
                    }
                    #endif
                    stage = "payment sheet"
                    let options: Set<Product.PurchaseOption> = [.appAccountToken(account)]
                    let purchase: Product.PurchaseResult
                    if #available(iOS 17, *), let scene = webView?.window?.windowScene {
                        purchase = try await product.purchase(confirmIn: scene, options: options)
                    } else {
                        // The app also supports the legacy UIWindow lifecycle without a scene.
                        purchase = try await product.purchase(options: options)
                    }
                    switch purchase {
                    case .success(let result):
                        guard let entry = evidence(result, account: account) else {
                            replyHandler(nil, "Apple purchase verification is pending."); return
                        }
                        replyHandler(entry, nil)
                    case .pending: replyHandler(["state":"pending"], nil)
                    case .userCancelled: replyHandler(["state":"cancelled"], nil)
                    @unknown default: replyHandler(nil, "Unknown Apple purchase status.")
                    }
                case "finish":
                    guard let id = data["transactionId"] as? String, let transaction = deliveries[id] else {
                        replyHandler(nil, "Transaction unavailable."); return
                    }
                    deliveries.removeValue(forKey: id)
                    await transaction.finish()
                    GameAppEvents.shared.settled(transaction)
                    replyHandler(true, nil)
                default: replyHandler(nil, "Unknown iOS command.")
                }
            } catch {
                let failure = error as NSError
                let cause = failure.userInfo[NSUnderlyingErrorKey] as? NSError
                let detail = cause.map { " / \($0.domain) \($0.code)" } ?? ""
                replyHandler(nil, "Apple \(stage): \(failure.localizedDescription) [\(failure.domain) \(failure.code)\(detail)]")
            }
        }
    }
}
import AppTrackingTransparency
import FBSDKCoreKit

@MainActor
final class GameAppEvents {
    static let shared = GameAppEvents()
    private var initialized = false
    private var requesting = false
    private var inWorld = false
    private var reportedWorld = false
    private var authorized: Bool { ATTrackingManager.trackingAuthorizationStatus == .authorized }

    func active() {
        guard UIApplication.shared.applicationState == .active,
              let token = Bundle.main.object(forInfoDictionaryKey: "FacebookClientToken") as? String,
              !token.isEmpty else { return }
        if ATTrackingManager.trackingAuthorizationStatus == .notDetermined {
            guard !requesting else { return }
            requesting = true
            ATTrackingManager.requestTrackingAuthorization { _ in
                Task { @MainActor in
                    self.requesting = false
                    if ATTrackingManager.trackingAuthorizationStatus != .notDetermined { self.active() }
                }
            }
            return
        }
        Settings.shared.isAdvertiserIDCollectionEnabled = authorized
        if #unavailable(iOS 17) { Settings.shared.isAdvertiserTrackingEnabled = authorized }
        guard authorized else { reportedWorld = false; return }
        if !initialized {
            Settings.shared.isAutoLogAppEventsEnabled = false
            _ = ApplicationDelegate.shared.application(UIApplication.shared, didFinishLaunchingWithOptions: nil)
            initialized = true
        }
        AppEvents.shared.activateApp()
        reportWorldIfNeeded()
    }

    private func reportWorldIfNeeded() {
        guard inWorld, !reportedWorld, initialized, authorized else { return }
        AppEvents.shared.logEvent(AppEvents.Name("world_enter"))
        reportedWorld = true
    }

    func gameplayEvent(_ name: String) {
        switch name {
        case "world_enter": inWorld = true; reportWorldIfNeeded()
        case "world_exit": inWorld = false; reportedWorld = false
        case "register" where initialized && authorized:
            AppEvents.shared.logEvent(.completedRegistration)
        case "view_ether" where initialized && authorized:
            AppEvents.shared.logEvent(.viewedContent, parameters: [.contentType: "ether_store"])
        default: break
        }
    }

    func settled(_ transaction: StoreKit.Transaction) {
        guard initialized, authorized, let price = transaction.price, let currency = transaction.currency?.identifier else { return }
        let parameters: [AppEvents.ParameterName: Any] = [.contentID: transaction.productID]
        if transaction.environment == .production {
            AppEvents.shared.logPurchase(amount: NSDecimalNumber(decimal: price).doubleValue, currency: currency, parameters: parameters)
        } else {
            AppEvents.shared.logEvent(AppEvents.Name("sandbox_purchase_verified"), parameters: parameters)
        }
    }
}
