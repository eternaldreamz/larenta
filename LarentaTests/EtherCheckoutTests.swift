import StoreKit
import StoreKitTest
import XCTest
@testable import Larenta

final class EtherCheckoutTests: XCTestCase {
    func testGameOriginSelection() {
        XCTAssertEqual(GameOrigin.select(defaultHost: nil), GameOrigin.live)
        XCTAssertEqual(GameOrigin.select(defaultHost: GameOrigin.live), GameOrigin.live)
        XCTAssertEqual(GameOrigin.select(defaultHost: GameOrigin.staging), GameOrigin.staging)
        XCTAssertEqual(GameOrigin.select(defaultHost: "unexpected.example"), GameOrigin.live)
    }

    @MainActor func testEtherCatalogAndInterruptedDelivery() async throws {
        let session = try SKTestSession(configurationFileNamed: "Larenta")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        let ids = [20, 60, 100, 220, 450, 900, 2000, 4500, 11000, 24000, 50000].map { "ether_\($0)" }
            + ["bundle_starter_kit", "bundle_adventurers_box", "bundle_reaper", "bundle_kitsune"]
        let bridge = StoreBridge()
        bridge.allowedHost = GameOrigin.staging
        func call(_ method: String, _ input: [String: Any]) async throws -> Any {
            try await withCheckedThrowingContinuation { continuation in
                bridge.handle(method, data: input) { value, message in
                    if let value { continuation.resume(returning: value) }
                    else { continuation.resume(throwing: NSError(domain: "StoreBridge", code: 1,
                                userInfo: [NSLocalizedDescriptionKey: message ?? method])) }
                }
            }
        }
        let rawProducts = try await call("products", ["ids": ids])
        let products = try XCTUnwrap(rawProducts as? [[String: String]])
        XCTAssertEqual(Set(products.compactMap { $0["id"] }), Set(ids))
        XCTAssertTrue(products.allSatisfy { !($0["price"] ?? "").isEmpty })
        let account = UUID()
        #if LARENTA_TESTFLIGHT
        bridge.allowedHost = GameOrigin.live
        do {
            _ = try await call("purchase", ["id": "ether_20", "account": account.uuidString])
            XCTFail("TestFlight must reject a live-host checkout")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Survive"))
        }
        bridge.allowedHost = GameOrigin.staging
        #endif
        let rawPurchase = try await call("purchase", ["id": "ether_20", "account": account.uuidString])
        let purchase = try XCTUnwrap(rawPurchase as? [String: String])
        let id = try XCTUnwrap(purchase["transactionId"])
        XCTAssertFalse(try XCTUnwrap(purchase["signedTransaction"]).isEmpty)
        let other = try await call("unfinished", ["account": UUID().uuidString])
        XCTAssertTrue(try XCTUnwrap(other as? [[String: String]]).isEmpty)
        let pending = try await call("unfinished", ["account": account.uuidString])
        XCTAssertEqual(try XCTUnwrap(pending as? [[String: String]]).first?["transactionId"], id)
        let transactions = session.allTransactions()
        XCTAssertEqual(transactions.count, 1)
        XCTAssertEqual(transactions.first?.productIdentifier, "ether_20")
        _ = try await call("finish", ["transactionId": id])
        let after = try await call("unfinished", ["account": account.uuidString])
        XCTAssertTrue(try XCTUnwrap(after as? [[String: String]]).isEmpty)
        for productID in ids where productID != "ether_20" {
            let raw = try await call("purchase", ["id": productID, "account": account.uuidString])
            let evidence = try XCTUnwrap(raw as? [String: String])
            let transactionID = try XCTUnwrap(evidence["transactionId"])
            XCTAssertFalse(try XCTUnwrap(evidence["signedTransaction"]).isEmpty)
            _ = try await call("finish", ["transactionId": transactionID])
        }
        XCTAssertEqual(Set(session.allTransactions().map { $0.productIdentifier }), Set(ids))
    }
}
