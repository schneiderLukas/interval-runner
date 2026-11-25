import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import 'geo.dart';

// ---------------------------------------------------------------------------
// Clocks
// ---------------------------------------------------------------------------

abstract class Clock {
  DateTime now();
}

class SystemClock implements Clock {
  const SystemClock();
  @override
  DateTime now() => DateTime.now();
}

/// Runs [factor] times faster than real time (simulator mode).
class ScaledClock implements Clock {
  ScaledClock(this.factor) : _realStart = DateTime.now();
  final double factor;
  final DateTime _realStart;

  @override
  DateTime now() {
    final real = DateTime.now().difference(_realStart).inMicroseconds;
    return _realStart.add(Duration(microseconds: (real * factor).round()));
  }
}

/// Clock moved by hand (tests).
class ManualClock implements Clock {
  ManualClock(this._now);
  DateTime _now;
  @override
  DateTime now() => _now;
  void advance(Duration d) => _now = _now.add(d);
}

// ---------------------------------------------------------------------------
// Location sources
// ---------------------------------------------------------------------------

class LocationError implements Exception {
  const LocationError(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract class LocationSource {
  Stream<LocationSample> get samples;

  /// Asks for permission and starts updates. Throws [LocationError].
  Future<void> start();
  Future<void> stop();
}

/// Real GPS via the geolocator plugin. Keeps running with the screen locked
/// on iOS (needs UIBackgroundModes "location" in Info.plist).
class GpsLocationSource implements LocationSource {
  final _controller = StreamController<LocationSample>.broadcast();
  StreamSubscription<Position>? _sub;

  @override
  Stream<LocationSample> get samples => _controller.stream;

  @override
  Future<void> start() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const LocationError(
          'Location services are off. Turn them on in Settings → Privacy & Security.');
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      throw const LocationError(
          'Location permission is needed to measure distance. '
          'Allow it in Settings → Interval Runner → Location.');
    }

    // iOS lets users share only an approximate location (km accuracy), which
    // is useless for intervals. Ask for precise location for this run.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      var acc = await Geolocator.getLocationAccuracy();
      if (acc == LocationAccuracyStatus.reduced) {
        acc = await Geolocator.requestTemporaryFullAccuracy(
            purposeKey: 'RunTracking');
      }
      if (acc == LocationAccuracyStatus.reduced) {
        throw const LocationError(
            'Interval Runner only has your approximate location, which is too '
            'imprecise for intervals. Turn on "Precise Location" in '
            'Settings → Interval Runner → Location.');
      }
    }

    final LocationSettings settings;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      settings = AppleSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        activityType: ActivityType.fitness,
        distanceFilter: 0,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
        allowBackgroundLocationUpdates: true,
      );
    } else {
      settings = const LocationSettings(
          accuracy: LocationAccuracy.best, distanceFilter: 0);
    }

    _sub = Geolocator.getPositionStream(locationSettings: settings).listen(
      (p) => _controller.add(LocationSample(
        time: p.timestamp,
        lat: p.latitude,
        lon: p.longitude,
        accuracy: p.accuracy,
        altitude: p.altitude,
      )),
      onError: (Object e) => debugPrint('GPS error: $e'),
    );
  }

  @override
  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
  }
}

/// A virtual runner that moves east at [speedFor] m/s (with a small natural
/// wobble), emitting one fix per simulated second. Used for testing on
/// Windows / in the browser.
class SimulatedRunner {
  SimulatedRunner({
    required this.speedFor,
    this.startLat = 48.2123, // Prater Hauptallee, Vienna: long and straight
    this.startLon = 16.4093,
    this.wobble = 0.04,
  });

  final double Function() speedFor;
  final double startLat;
  final double startLon;

  /// Relative speed variation (0.04 = ±4 %), so pace warnings can happen.
  final double wobble;

  double meters = 0;
  DateTime? _last;
  DateTime? _first;

  LocationSample next(DateTime now) {
    _first ??= now;
    if (_last != null) {
      final dt = now.difference(_last!).inMicroseconds / 1e6;
      final t = now.difference(_first!).inMicroseconds / 1e6;
      final v = speedFor() * (1 + wobble * sin(2 * pi * t / 90));
      meters += max(0, v) * dt;
    }
    _last = now;
    final (lat, lon) = moveEast(startLat, startLon, meters);
    return LocationSample(time: now, lat: lat, lon: lon, accuracy: 5);
  }
}

class SimulatedLocationSource implements LocationSource {
  SimulatedLocationSource({required this.runner, required this.clock});

  final SimulatedRunner runner;
  final Clock clock;
  final _controller = StreamController<LocationSample>.broadcast();
  Timer? _timer;

  @override
  Stream<LocationSample> get samples => _controller.stream;

  @override
  Future<void> start() async {
    final factor = clock is ScaledClock ? (clock as ScaledClock).factor : 1.0;
    final interval = Duration(microseconds: (1e6 / factor).round());
    _controller.add(runner.next(clock.now()));
    _timer = Timer.periodic(interval, (_) {
      _controller.add(runner.next(clock.now()));
    });
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
  }
}

// ---------------------------------------------------------------------------
// Heart rate
// ---------------------------------------------------------------------------

/// How the heart rate is measured during a run.
enum HeartRateMode {
  /// An Apple Health workout session runs (iOS 26+): AirPods Pro 3 and
  /// Apple Watch measure.
  session,

  /// Only heart rate that other devices write to Apple Health is read.
  samplesOnly,

  /// No heart rate (not available or not allowed).
  off,
}

/// One measurement; [at] is when it was measured (null: just now).
class HeartRateReading {
  const HeartRateReading(this.bpm, [this.at]);
  final int bpm;
  final DateTime? at;
}

abstract class HeartRateSource {
  Stream<HeartRateReading> get readings;

  /// The workout session stopped working; values may still come from other
  /// devices ([HeartRateMode.samplesOnly]).
  Stream<String> get failures;

  Future<HeartRateMode> start({required bool indoor});
  Future<void> stop();
}

/// Apple Health, through the app's own iOS code (AppDelegate.swift).
class HealthKitHeartRate implements HeartRateSource {
  static const _methods = MethodChannel('interval_runner/heart_rate');
  static const _events = EventChannel('interval_runner/heart_rate/bpm');

  /// Shows Apple's Health permission sheet the first time (afterwards iOS
  /// answers right away). Returns an error text if Apple Health can't be
  /// used (e.g. the install lost the Health permission), else null.
  static Future<String?> requestAuthorization() async {
    try {
      final ok = await _methods.invokeMethod<bool>('requestAuthorization');
      return ok == true ? null : 'Apple Health is not available.';
    } on MissingPluginException {
      return null; // not on an iPhone
    } on PlatformException catch (e) {
      return e.message ?? 'Apple Health is not available.';
    }
  }

  static final Stream<Map<Object?, Object?>> _all = _events
      .receiveBroadcastStream()
      .where((e) => e is Map)
      .cast<Map<Object?, Object?>>()
      .asBroadcastStream();

  @override
  Stream<HeartRateReading> get readings =>
      _all.where((e) => e['bpm'] is int).map((e) => HeartRateReading(
          e['bpm'] as int,
          e['at'] is int
              ? DateTime.fromMillisecondsSinceEpoch(e['at'] as int)
              : null));

  @override
  Stream<String> get failures =>
      _all.where((e) => e['failed'] != null).map((e) => '${e['failed']}');

  bool _started = false;

  @override
  Future<HeartRateMode> start({required bool indoor}) async {
    try {
      final r =
          await _methods.invokeMethod<String>('start', {'indoor': indoor});
      _started = true;
      return switch (r) {
        'session' => HeartRateMode.session,
        'query' => HeartRateMode.samplesOnly,
        _ => HeartRateMode.off,
      };
    } on MissingPluginException {
      return HeartRateMode.off;
    } on PlatformException catch (e) {
      debugPrint('Heart rate start failed: ${e.message}');
      return HeartRateMode.off;
    }
  }

  @override
  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    try {
      await _methods.invokeMethod<void>('stop');
    } on MissingPluginException {
      // not on iOS
    } on PlatformException catch (e) {
      debugPrint('Heart rate stop failed: ${e.message}');
    }
  }
}

/// A made-up heart rate for the simulator: rises with the effort of the
/// current step, a bit like a real one.
class SimulatedHeartRate implements HeartRateSource {
  SimulatedHeartRate({required this.targetFor, required this.clock});

  /// The heart rate the current step leads to.
  final int Function() targetFor;
  final Clock clock;

  final _controller = StreamController<HeartRateReading>.broadcast();
  Timer? _timer;
  double _bpm = 95;
  DateTime? _last;

  @override
  Stream<HeartRateReading> get readings => _controller.stream;

  @override
  Stream<String> get failures => const Stream.empty();

  @override
  Future<HeartRateMode> start({required bool indoor}) async {
    _last = clock.now();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final now = clock.now();
      final dt = now.difference(_last!).inMilliseconds / 1000;
      if (dt < 2) return; // one value every 2 simulated seconds
      _last = now;
      // Moves ~1/20 of the way to the target per second.
      final k = 1 - pow(0.95, dt);
      _bpm += (targetFor() - _bpm) * k;
      _controller.add(HeartRateReading(_bpm.round(), now));
    });
    return HeartRateMode.session;
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
  }
}
