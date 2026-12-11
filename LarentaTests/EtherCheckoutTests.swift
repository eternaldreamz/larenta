import StoreKit
import StoreKitTest
import XCTest

final class EtherCheckoutTests: XCTestCase {
    func testEtherCatalogAndInterruptedDelivery() async throws {
        let session = try SKTestSession(configurationFileNamed: "Larenta")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        let ids = [20, 60, 100, 220, 450, 900, 2000, 4500, 11000, 24000, 50000].map { "ether_\($0)" }
        let products = try await Product.products(for: ids)
        XCTAssertEqual(Set(products.map(\.id)), Set(ids))
        let pack = try XCTUnwrap(products.first { $0.id == "ether_20" })
        XCTAssertEqual(pack.type, .consumable)
        XCTAssertFalse(pack.displayPrice.isEmpty)
        let account = UUID()
        let purchase = try await pack.purchase(options: [.appAccountToken(account)])
        guard case .success(let result) = purchase, case .verified(let transaction) = result else {
            XCTFail("StoreKit did not return verified Ether purchase evidence"); return
        }
        XCTAssertEqual(transaction.appAccountToken, account)
        XCTAssertEqual(transaction.productID, pack.id)
        XCTAssertFalse(result.jwsRepresentation.isEmpty)
        var recovered = false
        for await entry in Transaction.unfinished {
            if case .verified(let pending) = entry, pending.id == transaction.id {
                recovered = true
                await pending.finish()
            }
        }
        XCTAssertTrue(recovered)
        for await entry in Transaction.unfinished {
            if case .verified(let pending) = entry { XCTAssertNotEqual(pending.id, transaction.id) }
        }
    }
}
