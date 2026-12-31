import Flutter
import UIKit
// For FlutterLocalNotificationsPlugin.setPluginRegistrantCallback.
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// App lock support (ADR-009). iOS has no way to block screenshots, so it
  /// reports them and screen recording instead, and tells the app when the
  /// phone locks.
  private var securityChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Lets reminders show while Tijori is open, and routes taps and the
    // Snooze / Dismiss buttons back to the app.
    UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // "Snooze" tapped while the app isn't running runs Dart in a background
    // isolate; it needs the plugins registered there too.
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { (registry) in
      GeneratedPluginRegistrant.register(with: registry)
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TijoriScreenSecurity") {
      setUpScreenSecurity(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TijoriLinks") {
      setUpLinks(messenger: registrar.messenger())
    }
  }

  /// Apple requires a working link to the Terms of Use (Apple's Standard
  /// EULA) next to the plans (ADR-018 phase 5): only this fixed address,
  /// Dart passes nothing. And Tijori's App Store page, to update: Dart
  /// passes only the store number, digits only.
  private var linksChannel: FlutterMethodChannel?

  private func setUpLinks(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "tijori/links", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      var address: String?
      switch call.method {
      case "openAppleTerms":
        address = "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
      case "openAppStore":
        if let id = (call.arguments as? [String: Any])?["id"] as? String,
          !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber })
        {
          address = "itms-apps://apps.apple.com/app/id\(id)"
        }
      default:
        break
      }
      guard let address = address, let url = URL(string: address) else {
        result(FlutterMethodNotImplemented)
        return
      }
      UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
    }
    linksChannel = channel
  }

  private func setUpScreenSecurity(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "tijori/screen_security", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "setSecure":
        // Not possible on iOS; screenshots and recording are reported below.
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    securityChannel = channel

    let center = NotificationCenter.default
    center.addObserver(
      forName: UIApplication.userDidTakeScreenshotNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.securityChannel?.invokeMethod("screenshot", arguments: nil)
    }
    center.addObserver(
      forName: UIScreen.capturedDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.securityChannel?.invokeMethod("captured", arguments: UIScreen.main.isCaptured)
    }
    // Sent when the phone locks (with a passcode set).
    center.addObserver(
      forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.securityChannel?.invokeMethod("screenOff", arguments: nil)
    }
  }
}
