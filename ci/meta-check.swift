@main struct Check {
    @MainActor static func main() {
        let app = GameAppEvents.shared
        let log = AppEvents.shared
        let purchase = StoreKit.Transaction(productID: "ether_20", environment: .production)
        let sandbox = StoreKit.Transaction(productID: "ether_20", environment: .sandbox)
        for status in [ATTrackingManager.Status.notDetermined, .denied, .restricted] {
            ATTrackingManager.trackingAuthorizationStatus = status
            app.active()
            app.gameplayEvent("register")
            app.gameplayEvent("view_ether")
            app.settled(purchase)
            app.settled(sandbox)
            precondition(log.events.isEmpty && ApplicationDelegate.shared.launches == 0)
        }
        precondition(ATTrackingManager.prompts == 1)
        ATTrackingManager.trackingAuthorizationStatus = .authorized
        app.active()
        app.gameplayEvent("world_enter")
        app.gameplayEvent("world_enter")
        app.gameplayEvent("register")
        app.gameplayEvent("view_ether")
        app.gameplayEvent("purchase")
        app.settled(sandbox)
        precondition(log.events == ["activate","world_enter","registration","view","sandbox_purchase_verified"])
        app.settled(purchase)
        precondition(log.events.last == "purchase" && log.events.count == 6)
        ATTrackingManager.trackingAuthorizationStatus = .denied
        app.active()
        app.gameplayEvent("register")
        app.settled(purchase)
        precondition(log.events.count == 6 && !Settings.shared.isAdvertiserIDCollectionEnabled)
        precondition(!Settings.shared.isAutoLogAppEventsEnabled && ApplicationDelegate.shared.launches == 1)
        print("PASS: permission pending, denied, restricted, granted and revoked; registration, views and purchase separation")
    }
}
