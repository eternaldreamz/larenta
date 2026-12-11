import UIKit
import WebKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        GameNotifications.shared.configure()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = GameController()
        self.window = window
        window.makeKeyAndVisible()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        GameNotifications.shared.receivedAPNsToken(deviceToken)
    }
}

final class GameController: UIViewController, WKNavigationDelegate {
    private let gameURL = URL(string: "https://game.larenta.world")!
    private var webView: WKWebView!
    private let store = StoreBridge()
    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.applicationNameForUserAgent = "LarentaIOS/1"
        configuration.userContentController.addScriptMessageHandler(store, contentWorld: .page, name: "larentaStore")
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        store.webView = webView
        store.listen()
        GameNotifications.shared.changed = { [weak self] in
            self?.webView.evaluateJavaScript("window.dispatchEvent(new Event('larenta-ios-notifications'))")
        }
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: safe.topAnchor),
            webView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: safe.trailingAnchor)
        ])
        openGame()
    }

    private func openGame() {
        webView.load(URLRequest(url: gameURL))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        openGame()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled, presentedViewController == nil else { return }
        let alert = UIAlertController(title: "Larenta", message: "The game could not be reached.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Retry", style: .default) { [weak self] _ in self?.openGame() })
        present(alert, animated: true)
    }
}
