import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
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
