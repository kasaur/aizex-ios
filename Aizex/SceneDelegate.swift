import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let window = UIWindow(windowScene: windowScene)
        window.backgroundColor = .white
        window.tintColor = Theme.accent
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = WebShellViewController()
        window.makeKeyAndVisible()
        self.window = window
    }
}
