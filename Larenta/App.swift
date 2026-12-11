import UIKit
import WebKit
import StoreKit

enum GameOrigin {
    static let live = "game.larenta.world"
    static let staging = "survive.eternaldreamz.co"
    static func select(defaultHost: String?, sandbox: Bool) -> String {
        defaultHost == staging || sandbox ? staging : live
    }

    static func launchHost() async -> String {
        let configured = Bundle.main.object(forInfoDictionaryKey: "LarentaDefaultHost") as? String
        #if !DEBUG && !targetEnvironment(simulator)
        // A signed sandbox installation must use the isolated account server
        // before any player logs in or requests a StoreKit product.
        if let result = try? await AppTransaction.shared,
           case .verified(let transaction) = result {
            return select(defaultHost: configured, sandbox: transaction.environment == .sandbox)
        }
        #endif
        return select(defaultHost: configured, sandbox: false)
    }
}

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
    private var gameURL: URL?
    private var webView: WKWebView!
    private let store = StoreBridge()
    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.applicationNameForUserAgent = "LarentaIOS/1"
        configuration.limitsNavigationsToAppBoundDomains = true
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
        Task { @MainActor in
            let host = await GameOrigin.launchHost()
            gameURL = URL(string: "https://\(host)")
            store.allowedHost = host
            openGame()
        }
    }

    private func openGame() {
        if let gameURL { webView.load(URLRequest(url: gameURL)) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        openGame()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame != false, let url = action.request.url else {
            decisionHandler(.allow); return
        }
        if let gameURL, url.scheme == "https", url.host == gameURL.host, url.port == nil || url.port == 443 {
            if action.targetFrame == nil { webView.load(action.request); decisionHandler(.cancel) }
            else { decisionHandler(.allow) }
            return
        }
        let isExternalCheckout = url.host == "eternaldreamz.co" && url.path.hasPrefix("/cart")
        if url.scheme == "https", action.navigationType == .linkActivated, !isExternalCheckout {
            UIApplication.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    #if targetEnvironment(simulator)
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard ProcessInfo.processInfo.arguments.contains("--verify-game-login") else { return }
        Task { @MainActor in
            let probe = """
            location.origin === 'https://game.larenta.world' &&
            !!navigator.serviceWorker && !!window.caches &&
            !!document.querySelector('#auth-form #password') &&
            document.querySelector('#auth-form').getBoundingClientRect().width > 0
            """
            for _ in 0..<90 {
                if let ready = try? await webView.evaluateJavaScript(probe) as? Bool, ready {
                    let marker = FileManager.default.temporaryDirectory.appendingPathComponent("larenta-login-ready")
                    try? Data("ready".utf8).write(to: marker, options: .atomic)
                    return
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
    #endif

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled, presentedViewController == nil else { return }
        let alert = UIAlertController(title: "Larenta", message: "The game could not be reached.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Retry", style: .default) { [weak self] _ in self?.openGame() })
        present(alert, animated: true)
    }
}
