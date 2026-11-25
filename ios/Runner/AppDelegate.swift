import EventKit
import Flutter
import UIKit

@UIApplicationMain
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      setUpCalendarChannel(controller.binaryMessenger)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private let eventStore = EKEventStore()

  /// Calendar permission: the device_calendar plugin only asks for the old
  /// (pre iOS 17) access, so the app asks for full access itself.
  private func setUpCalendarChannel(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "interval_runner/calendar", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "requestFullAccess", let store = self?.eventStore else {
        result(FlutterMethodNotImplemented)
        return
      }
      let done: (Bool, Error?) -> Void = { granted, _ in
        DispatchQueue.main.async { result(granted) }
      }
      if #available(iOS 17.0, *) {
        store.requestFullAccessToEvents(completion: done)
      } else {
        store.requestAccess(to: .event, completion: done)
      }
    }
  }
}
