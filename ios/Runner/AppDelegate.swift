import Flutter
import UIKit
import WebKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "com.wweiyi.mubangumi/cookies",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "getCookies":
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
          var merged: [String: String] = [:]
          for cookie in cookies {
            let domain = cookie.domain.lowercased()
            if domain.contains("bgm.tv") || domain.contains("bangumi.tv") || domain.contains("chii.in") {
              merged[cookie.name] = cookie.value
            }
          }
          let header = merged.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
          result(header)
        }
      case "clearCookies":
        let store = WKWebsiteDataStore.default()
        store.httpCookieStore.getAllCookies { cookies in
          let group = DispatchGroup()
          for cookie in cookies {
            let domain = cookie.domain.lowercased()
            if domain.contains("bgm.tv") || domain.contains("bangumi.tv") || domain.contains("chii.in") {
              group.enter()
              store.httpCookieStore.delete(cookie) {
                group.leave()
              }
            }
          }
          group.notify(queue: .main) {
            result(true)
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
