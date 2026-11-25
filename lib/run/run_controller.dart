import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/workout.dart';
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
  });

  /// No GPS distance; distance steps end with "Next".
  final bool treadmill;
  final bool autoPause;

  /// Use a virtual runner instead of real GPS (testing).
  final bool simulate;
  final double simulationSpeed;

  /// 0..1, how loud the countdown beeps are.
  final double beepVolume;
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
  late final LocationSource? _location;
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
          error = e is LocationError
              ? e.message
              : 'Could not start GPS: $e';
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
      cues.play(cuesFor(e,
          workoutName: engine.workoutName, useGps: engine.useGps));
    }
    if (engine.state == RunState.finished) _stopSources();
    notifyListeners();
  }

  void _stopSources() {
    _ticker?.cancel();
    _ticker = null;
    _sub?.cancel();
    _sub = null;
    _location?.stop();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopSources();
    if (cues is DeviceCuePlayer) {
      // Let the final "Workout complete" finish speaking before releasing audio.
      Future<void>.delayed(const Duration(seconds: 8), cues.dispose);
    } else {
      cues.dispose();
    }
    super.dispose();
  }
}
