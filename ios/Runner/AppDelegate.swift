import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    // Giữ màn hình sáng khi gia sư đọc mẫu giọng: lib/core/utils/screen_awake.dart.
    if let registrar = self.registrar(forPlugin: "ToptutorScreen") {
      FlutterMethodChannel(name: "toptutor/screen", binaryMessenger: registrar.messenger())
        .setMethodCallHandler { call, result in
          guard call.method == "keepOn" else {
            result(FlutterMethodNotImplemented)
            return
          }
          UIApplication.shared.isIdleTimerDisabled = (call.arguments as? Bool) ?? false
          result(nil)
        }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
