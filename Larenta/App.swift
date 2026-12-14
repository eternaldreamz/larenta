import AuthenticationServices
import GoogleSignIn
import UIKit
import WebKit

enum GameOrigin {
    static let live = "game.larenta.world"
    static let staging = "survive.eternaldreamz.co"
    static func select(defaultHost: String?) -> String {
        defaultHost == staging ? staging : live
    }
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        self.window = window
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--verify-game-login") {
            UserDefaults.standard.removeObject(forKey: "larenta.welcome.v1")
        }
        #endif
        if UserDefaults.standard.bool(forKey: "larenta.welcome.v1") {
            window.rootViewController = GameController()
        } else {
            let welcome = WelcomeController()
            welcome.accept = { [weak window] in
                UserDefaults.standard.set(true, forKey: "larenta.welcome.v1")
                window?.rootViewController = GameController()
                GameAppEvents.shared.active()
            }
            window.rootViewController = welcome
        }
        window.makeKeyAndVisible()
        GameNotifications.shared.configure()
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        if window?.rootViewController is GameController { GameAppEvents.shared.active() }
        GameNotifications.shared.refreshSoundsIfEnabled()
    }

    func application(_ app: UIApplication, open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        GIDSignIn.sharedInstance.handle(url)
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        GameNotifications.shared.receivedAPNsToken(deviceToken)
    }
}

private final class WelcomeController: UIViewController, WKNavigationDelegate {
    var accept: (() -> Void)?
    private let page = Bundle.main.url(forResource: "welcome", withExtension: "html", subdirectory: "Welcome")!
    override var prefersStatusBarHidden: Bool { true }

    override func loadView() {
        let intro = WKWebView()
        intro.navigationDelegate = self
        intro.scrollView.contentInsetAdjustmentBehavior = .never
        intro.isOpaque = false
        intro.backgroundColor = .black
        view = intro
        intro.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if url == page { decisionHandler(.allow); return }
        decisionHandler(.cancel)
        guard action.sourceFrame.isMainFrame, webView.url == page else { return }
        if url.absoluteString == "larenta-welcome://accept" {
            accept?()
            accept = nil
        } else if url.scheme == "https", ["larenta.world", "www.apple.com"].contains(url.host ?? "") {
            UIApplication.shared.open(url)
        }
    }

    #if targetEnvironment(simulator)
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard ProcessInfo.processInfo.arguments.contains("--verify-game-login") else { return }
        webView.evaluateJavaScript("if (document.querySelectorAll('nav a').length === 4) document.querySelector('.play').click()",
                                   completionHandler: nil)
    }
    #endif
}

final class GameController: UIViewController, WKNavigationDelegate {
    private var gameURL: URL?
    private var webView: WKWebView!
    private let store = StoreBridge()
    private let loginWorld = WKContentWorld.world(name: "LarentaGoogleLogin")
    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.applicationNameForUserAgent = "LarentaIOS/1 LarentaAppleLogin/1"
        configuration.limitsNavigationsToAppBoundDomains = true
        configuration.userContentController.addScriptMessageHandler(store, contentWorld: .page, name: "larentaStore")
        let events = """
        const report = name => window.webkit.messageHandlers.larentaStore.postMessage({method:'metaEvent', name}).catch(() => {});
        window.addEventListener('larenta-gameplay-ready', e => report(e.detail === true ? 'world_enter' : 'world_exit'));
        window.addEventListener('larenta-buy-ether-view', () => report('view_ether'));
        window.addEventListener('larenta-registration-completed', () => report('register'));
        """
        configuration.userContentController.addUserScript(WKUserScript(source: "(()=>{"+events+"})()", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let google = GoogleLogin()
        google.presenter = self
        let apple = AppleLogin()
        apple.presenter = self
        configuration.userContentController.addScriptMessageHandler(apple, contentWorld: loginWorld, name: "appleLogin")
        configuration.userContentController.addScriptMessageHandler(google, contentWorld: loginWorld, name: "googleLogin")
        configuration.userContentController.addUserScript(WKUserScript(source: GoogleLogin.script,
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: loginWorld))
        configuration.userContentController.addUserScript(WKUserScript(source: Self.edgeLayout,
            injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        store.webView = webView
        store.listen()
        GameNotifications.shared.changed = { [weak self] in
            self?.webView.evaluateJavaScript("window.dispatchEvent(new Event('larenta-ios-notifications'))")
        }
        // The game handles movement and pickup drags. Deliver their first touch immediately.
        webView.scrollView.delaysContentTouches = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        // Scenery fills the physical display. Only the controls use safe-area margins.
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        let configured = Bundle.main.object(forInfoDictionaryKey: "LarentaDefaultHost") as? String
        store.resolveHost(configured) { [weak self] host in
            guard let self else { return }
            self.gameURL = URL(string: "https://\(host)")
            apple.allowedHost = host
            google.allowedHost = host
            self.store.allowedHost = host
            self.openGame()
        }
    }

    // The full-size canvas and login wallpaper stay outside the control margins.
    // Use the larger horizontal inset on both sides, including after rotation.
    private static let edgeLayout = """
    (() => {
      const style = document.createElement('style');
      style.textContent = [
        ':root{--ios-side:max(env(safe-area-inset-left,0px),env(safe-area-inset-right,0px),var(--native-side,0px));--ios-bottom:max(env(safe-area-inset-bottom,0px),var(--native-bottom,0px));--popup-inset:max(var(--popup-edge,40px),calc(var(--ios-side) + 12px))!important}',
        '#ui.front-screen:is(.login-screen,.create-screen){padding-inline:calc(var(--ios-side) + 12px)!important;padding-bottom:calc(var(--ios-bottom) + 6px)!important}',
        'body:has(#ui.login-screen) #audio-settings{right:max(calc(var(--ios-side) + 12px),calc(50vw - 380px))!important;bottom:calc(var(--ios-bottom) + 12px)!important;width:48px;min-width:0;padding:0;font:7px Silkscreen}',
        '#ui.login-screen .brand-logo{margin-inline:auto}',
        '#ui.in-world{--hud-safe-left:calc(var(--ios-side) + 8px)!important;--hud-safe-right:var(--hud-safe-left)!important}',
        '#ui.in-world .action-bar{bottom:calc(var(--ios-bottom) + 8px)!important}',
        '#ui.cs-living :is(.cs-top,.cs-stage){left:calc(var(--ios-side) + 16px)!important;right:calc(var(--ios-side) + 16px)!important}',
        '#ui.cs-living .cs-strip{padding-inline:calc(var(--ios-side) + 16px)!important}',
        '#ui.in-world .cosmetic-shop{bottom:var(--ios-bottom)!important}',
        '@media(max-height:500px){#app #ui.in-world .window.game-window:not(.tutor-dialogue,.player-dialog,.quick-picker,.claim-window,.map-info-window,.stats-window,.npc-quest-picker,.enchant-side-by-side){max-height:calc(100dvh - var(--ios-bottom) - 16px)!important}}',
        '@media(max-height:410px){#ui.login-screen .brand-logo{max-height:38px!important}#ui.login-screen .footer{margin-top:4px!important}#ui.login-screen .auth form{padding-block:8px!important}#ui.login-screen .auth input{margin-bottom:6px!important}}'
      ].join(' ');
      document.head.append(style);
    })();
    """

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateControlInsets()
    }

    private func updateControlInsets() {
        guard let webView, webView.url != nil else { return }
        let insets = view.safeAreaInsets
        let side = Int(max(insets.left, insets.right).rounded(.up))
        let bottom = Int(insets.bottom.rounded(.up))
        webView.evaluateJavaScript("""
        document.documentElement.style.setProperty('--native-side','\(side)px');
        document.documentElement.style.setProperty('--native-bottom','\(bottom)px');
        """, completionHandler: nil)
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

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        updateControlInsets()
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.arguments.contains("--verify-game-login") else { return }
        guard webView.frame == view.bounds else { return }
        Task { @MainActor in
            let status = FileManager.default.temporaryDirectory.appendingPathComponent("larenta-login-status")
            func record(_ message: String) {
                try? Data(message.utf8).write(to: status, options: .atomic)
            }
            record("waiting for login form")
            let probe = """
            location.origin === 'https://\(gameURL?.host ?? "")' &&
            !!navigator.serviceWorker && !!window.caches &&
            !!document.querySelector('#auth-form #password') &&
            document.querySelector('#auth-form').getBoundingClientRect().width > 0 &&
            !!document.querySelector('#auth-form .apple-sign-in:not([hidden]):not(:disabled)') &&
            (() => {
              const panel = document.querySelector('.login-layout')?.getBoundingClientRect();
              return panel && panel.left >= \(Int(max(view.safeAreaInsets.left, view.safeAreaInsets.right))) &&
                     Math.abs(panel.left + panel.right - innerWidth) < 2;
            })()
            """
            for _ in 0..<90 {
                if let ready = try? await webView.evaluateJavaScript(probe) as? Bool, ready {
                    // Exercise the real isolated handler, including its host, challenge and window checks.
                    record("login form ready")
                    let bridgeProbe = """
                    const response = await fetch('/api/apple/challenge', {
                      method: 'POST', credentials: 'same-origin', redirect: 'error',
                      headers: {'Content-Type':'application/json'}, body: '{}'
                    });
                    if (!response.ok) return 'challenge HTTP '+response.status;
                    const {nonce} = await response.json();
                    if (!/^[A-Za-z0-9_-]{43}$/.test(nonce)) return 'bad challenge';
                    try { return await window.webkit.messageHandlers.appleLogin.postMessage(nonce); }
                    catch (e) { return 'native rejection: '+e.message; }
                    """
                    webView.callAsyncJavaScript(bridgeProbe, arguments: [:], in: nil, in: loginWorld) { result in
                        switch result {
                        case .success(let value):
                            let outcome = value as? String ?? "invalid reply"
                            record(outcome)
                            if outcome == "apple-request-ready" {
                                let marker = FileManager.default.temporaryDirectory.appendingPathComponent("larenta-login-ready")
                                try? Data(outcome.utf8).write(to: marker, options: .atomic)
                            }
                        case .failure(let error):
                            record("WebKit failed: "+error.localizedDescription)
                        }
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        #endif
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

@MainActor
private final class GoogleLogin: NSObject, WKScriptMessageHandlerWithReply {
    weak var presenter: UIViewController?
    var allowedHost: String?
    private var signingIn = false

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == "https",
              origin.host == allowedHost, [0, 443].contains(origin.port),
              let nonce = message.body as? String, nonce.utf8.count == 43,
              nonce.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil,
              let presenter, !signingIn else {
            replyHandler(nil, "Google sign-in is unavailable. Please try again.")
            return
        }
        signingIn = true
        Task { @MainActor in
            defer { signingIn = false }
            do {
                let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter,
                    hint: nil, additionalScopes: nil, nonce: nonce)
                guard let token = result.user.idToken?.tokenString else {
                    replyHandler(nil, "Google did not return a sign-in token.")
                    return
                }
                replyHandler(token, nil)
            } catch {
                if (error as NSError).code == GIDSignInError.canceled.rawValue {
                    replyHandler(NSNull(), nil)
                } else {
                    replyHandler(nil, "Google sign-in could not be completed. Please try again.")
                }
            }
        }
    }

    // The live login form is rendered after launch. Capture its existing button across redraws.
    // The isolated script keeps the token exchange and the challenge cookie in the same web view.
    static let script = """
    (() => {
      let pending = false;
      async function post(path, body) {
        const response = await fetch(path, {
          method: 'POST', credentials: 'same-origin', redirect: 'error',
          headers: {'Content-Type': 'application/json'}, body: JSON.stringify(body)
        });
        const result = await response.json();
        if (!response.ok) throw new Error(result.message || result.error || 'Sign-in failed.');
        return result;
      }
      document.addEventListener('click', async event => {
        const button = event.target.closest?.('#auth-form .google-sign-in, #auth-form .apple-sign-in');
        if (!event.isTrusted || !button || button.disabled) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        if (pending) return;
        pending = true;
        button.disabled = true;
        const warning = button.form.querySelector('[role="alert"]');
        if (warning) warning.textContent = '';
        try {
          const provider = button.classList.contains('apple-sign-in') ? 'apple' : 'google';
          const {nonce} = await post('/api/' + provider + '/challenge', {});
          const token = await window.webkit.messageHandlers[provider + 'Login'].postMessage(nonce);
          if (!token) return;
          await post('/api/auth/sign-in/social', {provider, idToken: {token, nonce}});
          location.reload();
        } catch (error) {
          if (warning) warning.textContent = error.message || 'Sign-in failed. Please try again.';
        } finally {
          pending = false;
          button.disabled = false;
        }
      }, true);
    })();
    """
}

@MainActor
private final class AppleLogin: NSObject, WKScriptMessageHandlerWithReply, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    weak var presenter: UIViewController?
    var allowedHost: String?
    private var reply: ((Any?, String?) -> Void)?
    private var anchor: UIWindow?
    private var authorization: ASAuthorizationController?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        let origin = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, origin.protocol == "https",
              origin.host == allowedHost, [0, 443].contains(origin.port),
              let nonce = message.body as? String, nonce.utf8.count == 43,
              nonce.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil,
              let window = presenter?.viewIfLoaded?.window, reply == nil else {
            #if targetEnvironment(simulator)
            replyHandler(nil, "main=\(message.frameInfo.isMainFrame) origin=\(origin.protocol)://\(origin.host):\(origin.port) allowed=\(allowedHost ?? "-") window=\(presenter?.viewIfLoaded?.window != nil) busy=\(reply != nil)")
            #else
            replyHandler(nil, "Apple sign-in unavailable. Please try again.")
            #endif
            return
        }
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.email]
        request.nonce = nonce
        let auth = ASAuthorizationController(authorizationRequests: [request])
        anchor = window
        reply = replyHandler
        authorization = auth
        auth.delegate = self
        auth.presentationContextProvider = self
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--verify-game-login") {
            finish("apple-request-ready", nil)
            return
        }
        #endif
        auth.performRequests()
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        anchor ?? ASPresentationAnchor()
    }

    private func finish(_ value: Any?, _ error: String?) {
        let complete = reply
        reply = nil
        authorization = nil
        anchor = nil
        complete?(value, error)
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization result: ASAuthorization) {
        guard let credential = result.credential as? ASAuthorizationAppleIDCredential,
              let data = credential.identityToken, let token = String(data: data, encoding: .utf8) else {
            finish(nil, "Apple did not return a sign-in token.")
            return
        }
        finish(token, nil)
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        if (error as? ASAuthorizationError)?.code == .canceled {
            finish(NSNull(), nil)
        } else {
            finish(nil, "Apple sign-in failed. Please try again.")
        }
    }
}
