import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var wasDeviceLocked = false
  private var deviceLockChannel: FlutterMethodChannel?
  private var apnsChannel: FlutterMethodChannel?
  private var lastApnsTokenHex: String?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self
    }

    // Listen for device lock (screen lock with passcode / Face ID)
    NotificationCenter.default.addObserver(
      forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.wasDeviceLocked = true
    }

    // Request APNs remote notification registration
    application.registerForRemoteNotifications()

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // Method channel to check if device was locked while app was in background
    let channel = FlutterMethodChannel(
      name: "com.studentportal.device_lock",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] (call, result) in
      if call.method == "checkAndResetDeviceLocked" {
        let isProtectedUnavailable = !UIApplication.shared.isProtectedDataAvailable
        let locked = (self?.wasDeviceLocked ?? false) || isProtectedUnavailable
        self?.wasDeviceLocked = false
        result(locked)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    deviceLockChannel = channel

    // Method channel to trigger/observe APNs registration after UIScene & Firebase init
    let pushChannel = FlutterMethodChannel(
      name: "com.studentportal.apns",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    pushChannel.setMethodCallHandler { [weak self] (call, result) in
      switch call.method {
      case "registerForRemoteNotifications":
        DispatchQueue.main.async {
          UIApplication.shared.registerForRemoteNotifications()
        }
        result(self?.lastApnsTokenHex)
      case "getCachedApnsToken":
        result(self?.lastApnsTokenHex)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    apnsChannel = pushChannel
  }

  // Forward foreground notification callbacks to FlutterAppDelegate plugins
  // (FLTFirebaseMessagingPlugin handles remote FCM + Messaging#onMessage;
  // FlutterLocalNotificationsPlugin handles local banners).
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    super.userNotificationCenter(
      center,
      willPresent: notification,
      withCompletionHandler: completionHandler
    )
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    let tokenParts = deviceToken.map { data in String(format: "%02.2hhx", data) }
    let token = tokenParts.joined()
    lastApnsTokenHex = token
    NSLog("[APNS] Successfully registered for remote notifications. APNs Token: %@", token)
    DispatchQueue.main.async { [weak self] in
      self?.apnsChannel?.invokeMethod("onApnsTokenRegistered", arguments: token)
    }
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    NSLog("[APNS] Failed to register for remote notifications: %@", error.localizedDescription)
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }
}
