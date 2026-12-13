# Larenta

Official Larenta Windows launcher downloads.

Download: https://larenta.world/download

## Larenta for iPhone

Open `Larenta.xcodeproj` on a Mac, select the **Larenta** scheme and an iPhone simulator, and press **Command-R**. The first build downloads Firebase through Swift Package Manager. The landscape app opens the hosted game at [game.larenta.world](https://game.larenta.world). Gameplay, player accounts and Ether balances are maintained by the game server.

Use **Product → Test** to run the StoreKit tests. For the simulator checkout and hosted login checks together, run `bash ci/verify-simulator.sh` from the repository root. The tests exercise all eleven Ether packs in the catalog and check interrupted delivery for the smallest pack.

For a signed build, configure the Apple team for `game.larenta.world`, its push-enabled provisioning profile, and the matching Firebase Apple client plist. Keep signing keys in the provider's secure configuration. Codemagic reads the encoded client plist from `GOOGLE_SERVICE_INFO_PLIST_BASE64` in the `larenta_ios_release` group. Start **Larenta signed iPhone build** manually to generate the IPA.

The Codemagic TestFlight build opens [Survive](https://survive.eternaldreamz.co) using `ci/TestFlight.xcconfig`. Normal Xcode builds default to the live game. Testers use the accounts and characters stored on the selected server. Apple sandbox purchases cannot credit live Ether balances. Check a purchase and a lock-screen notification on a physical iPhone before distribution. The full game source and server deployment guide are in the private Mac handoff.
