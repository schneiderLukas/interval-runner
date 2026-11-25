import EventKit
import Flutter
import HealthKit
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
      heartRate.register(controller.binaryMessenger)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private let eventStore = EKEventStore()
  private let heartRate = HeartRateBridge()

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

/// Live heart rate (AirPods Pro 3, Apple Watch, Bluetooth chest straps)
/// through Apple Health.
///
/// On iOS 26+ it runs an Apple Health workout session while running: that is
/// what makes AirPods measure and report the heart rate. The workout itself
/// is discarded at the end (runs go to Strava, not Apple Health).
/// Without a session (older iOS, or the session failed) it reads heart rate
/// samples that other devices write to Apple Health during the run.
///
/// Events to Dart: {"bpm": Int, "at": ms since 1970} for each value,
/// {"failed": String} when the workout session stopped working.
final class HeartRateBridge: NSObject, FlutterStreamHandler {
  private let store = HKHealthStore()
  private let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate)!
  private let bpmUnit = HKUnit.count().unitDivided(by: .minute())
  private var sink: FlutterEventSink?
  private var query: HKAnchoredObjectQuery?
  private var session: AnyObject?  // HKWorkoutSession (iOS 26+)
  private var builder: AnyObject?  // HKLiveWorkoutBuilder (iOS 26+)
  private var startDate = Date()

  func register(_ messenger: FlutterBinaryMessenger) {
    let methods = FlutterMethodChannel(name: "interval_runner/heart_rate", binaryMessenger: messenger)
    methods.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      switch call.method {
      case "isAvailable":
        result(HKHealthStore.isHealthDataAvailable())
      case "requestAuthorization":
        self.requestAuthorization(result)
      case "start":
        let args = call.arguments as? [String: Any]
        self.start(indoor: args?["indoor"] as? Bool ?? false, result)
      case "stop":
        self.stop()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    FlutterEventChannel(name: "interval_runner/heart_rate/bpm", binaryMessenger: messenger)
      .setStreamHandler(self)
    endOrphanedSession()
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  private func requestAuthorization(_ result: @escaping FlutterResult) {
    guard HKHealthStore.isHealthDataAvailable() else {
      result(false)
      return
    }
    store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [hrType]) { ok, error in
      DispatchQueue.main.async {
        if let error = error {
          // E.g. the app is missing the HealthKit entitlement.
          result(FlutterError(code: "auth", message: error.localizedDescription, details: nil))
        } else {
          result(ok)
        }
      }
    }
  }

  /// Result: "session" (workout session running), "query" (only reading
  /// samples others write) or "unavailable".
  private func start(indoor: Bool, _ result: @escaping FlutterResult) {
    stop()
    guard HKHealthStore.isHealthDataAvailable() else {
      result("unavailable")
      return
    }
    startDate = Date()
    #if compiler(>=6.2)
      if #available(iOS 26.0, *) {
        let config = HKWorkoutConfiguration()
        config.activityType = .running
        config.locationType = indoor ? .indoor : .outdoor
        do {
          let s = try HKWorkoutSession(healthStore: store, configuration: config)
          let b = s.associatedWorkoutBuilder()
          b.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: config)
          s.delegate = self
          b.delegate = self
          session = s
          builder = b
          s.startActivity(with: startDate)
          b.beginCollection(withStart: startDate) { [weak self] ok, error in
            if !ok { self?.sessionFailed(error?.localizedDescription ?? "Could not start") }
          }
          result("session")
          return
        } catch {
          // fall back to reading samples
        }
      }
    #endif
    startQuery(from: startDate)
    result("query")
  }

  private func stop() {
    if let q = query {
      store.stop(q)
      query = nil
    }
    #if compiler(>=6.2)
      if #available(iOS 26.0, *), let s = session as? HKWorkoutSession {
        let b = builder as? HKLiveWorkoutBuilder
        s.delegate = nil
        b?.delegate = nil
        let end = Date()
        s.stopActivity(with: end)
        if let b = b {
          b.endCollection(withEnd: end) { _, _ in
            b.discardWorkout()
            s.end()
          }
        } else {
          s.end()
        }
      }
    #endif
    session = nil
    builder = nil
  }

  /// The workout session stopped working (e.g. another workout app took
  /// over): tell Dart and read samples instead.
  fileprivate func sessionFailed(_ message: String) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, self.session != nil else { return }
      self.session = nil
      self.builder = nil
      if self.query == nil { self.startQuery(from: self.startDate) }
      self.sink?(["failed": message])
    }
  }

  /// A session left over from a crash would keep the "workout" running.
  private func endOrphanedSession() {
    #if compiler(>=6.2)
      if #available(iOS 26.0, *) {
        store.recoverActiveWorkoutSession { s, _ in
          guard let s = s else { return }
          let b = s.associatedWorkoutBuilder()
          b.endCollection(withEnd: Date()) { _, _ in
            b.discardWorkout()
            s.end()
          }
        }
      }
    #endif
  }

  private func startQuery(from: Date) {
    let predicate = HKQuery.predicateForSamples(withStart: from, end: nil, options: .strictStartDate)
    let handler: (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, Error?) -> Void = {
      [weak self] _, samples, _, _, _ in
      guard let self = self, let samples = samples as? [HKQuantitySample] else { return }
      // Batches (e.g. from a watch) keep their own times.
      for s in samples.sorted(by: { $0.endDate < $1.endDate }) {
        self.send(s.quantity.doubleValue(for: self.bpmUnit), at: s.endDate)
      }
    }
    let q = HKAnchoredObjectQuery(
      type: hrType, predicate: predicate, anchor: nil, limit: HKObjectQueryNoLimit,
      resultsHandler: handler)
    q.updateHandler = handler
    store.execute(q)
    query = q
  }

  fileprivate func send(_ bpm: Double, at: Date) {
    let event: [String: Any] = ["bpm": Int(bpm.rounded()), "at": Int(at.timeIntervalSince1970 * 1000)]
    DispatchQueue.main.async { [weak self] in
      self?.sink?(event)
    }
  }
}

#if compiler(>=6.2)
  @available(iOS 26.0, *)
  extension HeartRateBridge: HKLiveWorkoutBuilderDelegate, HKWorkoutSessionDelegate {
    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
      guard let hr = HKQuantityType.quantityType(forIdentifier: .heartRate),
        collectedTypes.contains(hr),
        let stats = workoutBuilder.statistics(for: hr),
        let q = stats.mostRecentQuantity()
      else { return }
      let at = stats.mostRecentQuantityDateInterval()?.end ?? Date()
      send(q.doubleValue(for: HKUnit.count().unitDivided(by: .minute())), at: at)
    }

    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    func workoutSession(
      _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
      from fromState: HKWorkoutSessionState, date: Date
    ) {}

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
      sessionFailed(error.localizedDescription)
    }
  }
#endif
