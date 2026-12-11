import StoreKit
import StoreKitTest
import XCTest
@testable import Larenta

final class EtherCheckoutTests: XCTestCase {
    func testGameOriginSelection() {
        XCTAssertEqual(GameOrigin.select(defaultHost: GameOrigin.live, sandbox: true), GameOrigin.staging)
        XCTAssertEqual(GameOrigin.select(defaultHost: GameOrigin.live, sandbox: false), GameOrigin.live)
        XCTAssertEqual(GameOrigin.select(defaultHost: GameOrigin.staging, sandbox: false), GameOrigin.staging)
        XCTAssertEqual(GameOrigin.select(defaultHost: "unexpected.example", sandbox: false), GameOrigin.live)
    }

    @MainActor func testEtherCatalogAndInterruptedDelivery() async throws {
        let session = try SKTestSession(configurationFileNamed: "Larenta")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        let ids = [20, 60, 100, 220, 450, 900, 2000, 4500, 11000, 24000, 50000].map { "ether_\($0)" }
        let bridge = StoreBridge()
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
        let rawPurchase = try await call("purchase", ["id": "ether_20", "account": account.uuidString])
        let purchase = try XCTUnwrap(rawPurchase as? [String: String])
        let id = try XCTUnwrap(purchase["transactionId"])
        XCTAssertFalse(try XCTUnwrap(purchase["signedTransaction"]).isEmpty)
        let other = try await call("unfinished", ["account": UUID().uuidString])
        XCTAssertTrue(try XCTUnwrap(other as? [[String: String]]).isEmpty)
        let pending = try await call("unfinished", ["account": account.uuidString])
        XCTAssertEqual(try XCTUnwrap(pending as? [[String: String]]).first?["transactionId"], id)
        _ = try await call("finish", ["transactionId": id])
        let after = try await call("unfinished", ["account": account.uuidString])
        XCTAssertTrue(try XCTUnwrap(after as? [[String: String]]).isEmpty)
    }
}
