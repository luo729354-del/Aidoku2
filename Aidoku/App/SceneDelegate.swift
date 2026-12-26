//
//  SceneDelegate.swift
//  Aidoku (iOS)
//
//  Created by Skitty on 12/29/21.
//

import UIKit
import SwiftUI

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    private static let bannerHeight: CGFloat = 30

    var window: UIWindow?
    private var incognitoBannerView: UIView?

    var totalBannerHeight: CGFloat {
        incognitoBannerView?.frame.height ?? 0
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let windowScene = scene as? UIWindowScene {
            let bar = UITabBarAppearance()
            bar.configureWithOpaqueBackground()
            bar.backgroundColor = UIColor { traits in
                traits.userInterfaceStyle == .dark ? .black : .white
            }
            bar.backgroundEffect = nil
            UITabBar.appearance().standardAppearance = bar
            UITabBar.appearance().scrollEdgeAppearance = bar
            let window = UIWindow(windowScene: windowScene)
            window.rootViewController = OfflineRootController()
            window.tintColor = .systemPink
            self.window = window
            window.makeKeyAndVisible()
        }
    }

    let contentHideView: UIView = {
        let view = UIView(frame: UIScreen.main.bounds)
        view.backgroundColor = .systemBackground
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        return view
    }()

    func sceneWillEnterForeground(_ scene: UIScene) {
        contentHideView.removeFromSuperview()
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        contentHideView.removeFromSuperview()


    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        if AppSettings.general.incognitoMode.get() {
            (scene as? UIWindowScene)?.windows.first?.addSubview(contentHideView)
        }
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        didUpdate previousCoordinateSpace: any UICoordinateSpace,
        interfaceOrientation previousInterfaceOrientation: UIInterfaceOrientation,
        traitCollection previousTraitCollection: UITraitCollection
    ) {
        let newOrientation = if #available(iOS 16.0, *) {
            windowScene.effectiveGeometry.interfaceOrientation
        } else {
            windowScene.interfaceOrientation
        }
        guard newOrientation != previousInterfaceOrientation else { return }
        NotificationCenter.default.post(name: .orientationDidChange, object: newOrientation)
    }
}

// Keep all tabs inside the same top boundary, even while SwiftUI is switching
// navigation controllers. The reader presents full-screen above this container.
private final class OfflineRootController: UIViewController {
    private var detailBack: OfflineEdgeBack?
    private let home = UIHostingController(rootView: OfflineHome())

    override var prefersStatusBarHidden: Bool { false }
    override var childForStatusBarStyle: UIViewController? { home }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        home.supportedInterfaceOrientations
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        addChild(home)
        let content = home.view!
        content.translatesAutoresizingMaskIntoConstraints = false
        content.clipsToBounds = true
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        home.didMove(toParent: self)
        detailBack = OfflineEdgeBack(on: content, enabled: { [weak self] in
            guard let self, self.presentedViewController == nil,
                  self.home.presentedViewController == nil else { return false }
            return OfflineShelf.shared.detail != nil
        }, back: {
            OfflineShelf.shared.detail = nil
        })
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setNeedsStatusBarAppearanceUpdate()
    }
}
