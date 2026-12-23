import Flutter
import UIKit
import UserNotifications
import WebKit

final class DeepLinkBridge {
  static let shared = DeepLinkBridge()

  private var channel: FlutterMethodChannel?
  private var pendingLink: String?
  private var isDartReady = false

  private init() {}

  func configure(binaryMessenger: FlutterBinaryMessenger) {
    let deepLinkChannel = FlutterMethodChannel(
      name: "com.wweiyi.mubangumi/deeplink",
      binaryMessenger: binaryMessenger
    )
    deepLinkChannel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "getInitialLink":
        self.isDartReady = true
        let initial = self.pendingLink
        self.pendingLink = nil
        result(initial)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = deepLinkChannel
  }

  func handle(url: URL) {
    let raw = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { return }
    let deliver = {
      if self.isDartReady, let channel = self.channel {
        channel.invokeMethod("onLink", arguments: raw)
      } else {
        self.pendingLink = raw
      }
    }
    if Thread.isMainThread {
      deliver()
    } else {
      DispatchQueue.main.async(execute: deliver)
    }
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self
    }
    if let url = launchOptions?[.url] as? URL {
      DeepLinkBridge.shared.handle(url: url)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    DeepLinkBridge.shared.handle(url: url)
    return super.application(app, open: url, options: options) || true
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let messenger = engineBridge.applicationRegistrar.messenger()
    DeepLinkBridge.shared.configure(binaryMessenger: messenger)

    let channel = FlutterMethodChannel(
      name: "com.wweiyi.mubangumi/cookies",
      binaryMessenger: messenger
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
          DispatchQueue.main.async {
            result(header)
          }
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
