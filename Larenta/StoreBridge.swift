import StoreKit
import WebKit

@MainActor
final class StoreBridge: NSObject, WKScriptMessageHandlerWithReply {
    private var deliveries: [String: Transaction] = [:]
    private var listener: Task<Void, Never>?
    weak var webView: WKWebView?
    var allowedHost: String?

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
            do {
                switch method {
                case "pushStatus":
                    replyHandler(await GameNotifications.shared.status(), nil)
                case "pushEnabled":
                    let allowed = try await GameNotifications.shared.setEnabled(data["enabled"] as? Bool == true,
                                                                               offers: data["offers"] as? Bool == true)
                    replyHandler(allowed, nil)
                case "products":
                    let ids = data["ids"] as? [String] ?? []
                    let products = try await Product.products(for: Array(ids.prefix(32)))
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
                    #if !DEBUG && !targetEnvironment(simulator)
                    guard case .verified(let installation) = try await AppTransaction.shared else {
                        replyHandler(nil, "Apple could not verify this installation. Try again."); return
                    }
                    let storeHost = installation.environment == .sandbox ? GameOrigin.staging : GameOrigin.live
                    guard allowedHost == storeHost else {
                        replyHandler(nil, "This Apple purchase environment cannot buy Ether on this server. You can continue playing."); return
                    }
                    #endif
                    guard let id = data["id"] as? String,
                          let product = try await Product.products(for: [id]).first,
                          product.type == .consumable else {
                        replyHandler(nil, "This Ether pack is unavailable."); return
                    }
                    switch try await product.purchase(options: [.appAccountToken(account)]) {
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
                    await transaction.finish()
                    deliveries.removeValue(forKey: id)
                    replyHandler(true, nil)
                default: replyHandler(nil, "Unknown iOS command.")
                }
            } catch { replyHandler(nil, error.localizedDescription) }
        }
    }
}
