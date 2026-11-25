import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/workout.dart';
import '../strava/upload_queue.dart';
import 'announcer.dart';
import 'cue_player.dart';
import 'geo.dart';
import 'run_engine.dart';
import 'sources.dart';

/// Options chosen before a run.
class RunOptions {
  const RunOptions({
    this.treadmill = false,
    this.autoPause = false,
    this.simulate = false,
    this.simulationSpeed = 10,
    this.beepVolume = 0.25,
    this.heartRate = true,
  });

  /// No GPS distance; distance steps end with "Next".
  final bool treadmill;
  final bool autoPause;

  /// Use a virtual runner instead of real GPS (testing).
  final bool simulate;
  final double simulationSpeed;

  /// 0..1, how loud the countdown beeps are.
  final double beepVolume;

  /// Heart rate from AirPods / Apple Watch via Apple Health.
  final bool heartRate;
}

/// Runs a workout: connects the [RunEngine] to the clock, GPS and voice.
class RunController extends ChangeNotifier {
  RunController({
    required Workout workout,
    required this.options,
    Clock? clock,
    LocationSource? location,
    CuePlayer? cues,
    Duration? tickInterval,
    HeartRateSource? heartRate,
    this.uploads,
  })  : engine = RunEngine(
          workout: workout,
          useGps: !options.treadmill,
          autoPause: options.autoPause && !options.treadmill,
        ),
        clock = clock ??
            (options.simulate
                ? ScaledClock(options.simulationSpeed)
                : const SystemClock()),
        cues = cues ?? DeviceCuePlayer(beepVolume: options.beepVolume) {
    _location = location ?? _defaultLocation();
    _heartRate = heartRate ?? _defaultHeartRate();
    _tickInterval = tickInterval ??
        Duration(
            milliseconds: options.simulate
                ? (250 / options.simulationSpeed).ceil().clamp(16, 250)
                : 250);
  }

  final RunOptions options;
  final RunEngine engine;
  final Clock clock;
  final CuePlayer cues;

  /// Where finished runs go for the Strava upload (null in some tests).
  final UploadQueue? uploads;

  /// Set when the finished run was handed to [uploads]; completes once it is
  /// safely stored on the phone (throws if saving failed).
  Future<PendingUpload>? savedRun;

  /// Runs shorter than this are not uploaded (accidental starts).
  static const minUploadDuration = Duration(seconds: 60);

  /// After finishing, GPS keeps the app awake at most this long so the
  /// upload can complete with the screen locked.
  static const uploadGrace = Duration(seconds: 60);

  bool _finishHandled = false;
  late final LocationSource? _location;
  late final HeartRateSource? _heartRate;
  final List<StreamSubscription<Object>> _hrSubs = [];

  /// How the heart rate is measured (null until it started, or without).
  HeartRateMode? heartRateMode;
  late final Duration _tickInterval;

  SimulatedRunner? simulatedRunner;
  StreamSubscription<LocationSample>? _sub;
  Timer? _ticker;
  bool _disposed = false;

  /// Set when GPS could not start (e.g. permission denied).
  String? error;

  /// In simulator mode the virtual runner taps "Next" on manual steps
  /// after this much simulated time.
  static const simulatedManualStep = Duration(seconds: 20);

  LocationSource? _defaultLocation() {
    if (options.simulate) {
      if (options.treadmill) return null;
      simulatedRunner = SimulatedRunner(speedFor: _simulatedSpeed);
      return SimulatedLocationSource(runner: simulatedRunner!, clock: clock);
    }
    // In treadmill mode GPS is still started on iOS only to keep the app
    // running with the screen locked; its distance is ignored.
    if (options.treadmill &&
        (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS)) {
      return null;
    }
    return GpsLocationSource();
  }

  HeartRateSource? _defaultHeartRate() {
    if (!options.heartRate) return null;
    if (options.simulate) {
      return SimulatedHeartRate(targetFor: _simulatedHeartRate, clock: clock);
    }
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return null;
    return HealthKitHeartRate();
  }

  int _simulatedHeartRate() => switch (engine.current.step.type) {
        StepType.fast => 172,
        StepType.easy => 148,
        StepType.warmUp || StepType.coolDown => 135,
        StepType.jog => 140,
        StepType.rest => 115,
      };

  /// Speed of the virtual runner: the step's target pace, else a typical pace.
  double _simulatedSpeed() {
    final s = engine.current.step;
    if (s.type == StepType.rest) return 1.2; // walking
    final pace = s.pace?.middle ?? defaultPaceFor[s.type]!.toDouble();
    return 1000 / pace;
  }

  DateTime now() => clock.now();

  /// Fixes older than this (compared with the clock) are stale cached
  /// positions and are ignored.
  static const maxFixAge = Duration(seconds: 10);

  Future<void> start() async {
    await cues.init();
    if (_disposed) return;
    final loc = _location;
    if (loc != null) {
      _sub = loc.samples.listen((s) {
        if (clock.now().difference(s.time) > maxFixAge) return;
        engine.onLocation(s);
        _flush();
      });
      try {
        await loc.start();
      } catch (e) {
        // In treadmill mode GPS is optional (only keeps the app awake).
        if (!options.treadmill) {
          await _sub?.cancel();
          _sub = null;
          await loc.stop();
          if (_disposed) return;
          error = e is LocationError ? e.message : 'Could not start GPS: $e';
          notifyListeners();
          return;
        }
      }
    }
    if (_disposed) {
      // The screen was closed while GPS was starting.
      _stopSources();
      return;
    }
    engine.start(clock.now());
    _flush();
    _ticker = Timer.periodic(_tickInterval, (_) => _onTick());
    _startHeartRate();
  }

  /// Heart rate is a bonus: the run never waits for it or fails because of it.
  Future<void> _startHeartRate() async {
    final hr = _heartRate;
    if (hr == null) return;
    _hrSubs
      ..add(hr.readings.listen((r) {
        // Measured a moment ago; never "in the future" of the run clock.
        final now = clock.now();
        final at = r.at == null || r.at!.isAfter(now) ? now : r.at!;
        engine.onHeartRate(r.bpm, at);
      }))
      ..add(hr.failures.listen((why) {
        debugPrint('Heart rate session failed: $why');
        if (_disposed) return;
        heartRateMode = HeartRateMode.samplesOnly;
        notifyListeners();
      }));
    try {
      final mode = await hr.start(indoor: options.treadmill);
      if (_disposed || engine.state == RunState.finished) {
        _stopHeartRate();
        return;
      }
      heartRateMode = mode;
    } catch (e) {
      debugPrint('Heart rate failed: $e');
      if (_disposed) return;
      heartRateMode = HeartRateMode.off;
    }
    notifyListeners();
  }

  void _stopHeartRate() {
    for (final s in _hrSubs) {
      s.cancel();
    }
    _hrSubs.clear();
    _heartRate?.stop().catchError((Object e) {
      debugPrint('Heart rate stop failed: $e');
    });
  }

  void _onTick() {
    final t = clock.now();
    engine.tick(t);
    if (options.simulate &&
        engine.state == RunState.running &&
        engine.current.step.endKind == EndKind.manual &&
        t.difference(engine.stepStart!) >= simulatedManualStep) {
      engine.skip(t);
    }
    _flush();
  }

  void pause() {
    engine.pause(clock.now());
    _flush();
  }

  void resume() {
    engine.resume(clock.now());
    _flush();
  }

  void skip() {
    engine.skip(clock.now());
    _flush();
  }

  void finish() {
    engine.finish(clock.now());
    _flush();
  }

  void _flush() {
    if (_disposed) return;
    for (final e in engine.takeEvents()) {
      cues.play(
          cuesFor(e, workoutName: engine.workoutName, useGps: engine.useGps));
    }
    if (engine.state == RunState.finished && !_finishHandled) {
      _finishHandled = true;
      _ticker?.cancel();
      _ticker = null;
      _stopHeartRate(); // ends the Apple Health workout session
      _saveThenStop();
    }
    notifyListeners();
  }

  /// Saves the finished run right away. This must not wait for the summary
  /// screen: with the phone locked in a pocket, no screen is built until the
  /// app is opened again, and iOS may end the app before that. GPS keeps the
  /// app running until the run is stored (and briefly for the upload).
  Future<void> _saveThenStop() async {
    final q = uploads;
    final r = engine.result;
    if (q != null && !options.simulate && r.active >= minUploadDuration) {
      final saved = savedRun = q.add(r);
      try {
        await saved;
        final grace = Completer<void>();
        final timer = Timer(uploadGrace, grace.complete);
        await Future.any([q.processAll(), grace.future]);
        timer.cancel();
      } catch (e) {
        debugPrint('Saving the run failed: $e');
      }
    }
    _stopSources();
  }

  void _stopSources() {
    _ticker?.cancel();
    _ticker = null;
    _stopHeartRate();
    _sub?.cancel();
    _sub = null;
    _location?.stop();
  }

  @override
  void dispose() {
    _disposed = true;
    // A finished run may still be saving; it stops GPS itself when done.
    if (!_finishHandled) _stopSources();
    if (cues is DeviceCuePlayer) {
      // Let the final "Workout complete" finish speaking before releasing audio.
      Future<void>.delayed(const Duration(seconds: 8), cues.dispose);
    } else {
      cues.dispose();
    }
    super.dispose();
  }
}
