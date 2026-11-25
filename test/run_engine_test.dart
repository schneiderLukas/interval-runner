import 'package:flutter_test/flutter_test.dart';
import 'package:interval_runner/models/templates.dart';
import 'package:interval_runner/models/workout.dart';
import 'package:interval_runner/run/geo.dart';
import 'package:interval_runner/run/run_engine.dart';
import 'package:interval_runner/run/sources.dart';

final t0 = DateTime(2026, 12, 1, 18);

/// Runs [e] with a virtual runner: one GPS fix every [fixEvery] seconds and a
/// tick every second, until the workout ends or [maxSeconds] pass.
/// [speed] gives the runner's speed (m/s) for the current second.
/// [onSecond] can pause / skip etc. Returns all events.
List<RunEvent> drive(
  RunEngine e, {
  required double Function(int sec) speed,
  int fixEvery = 1,
  int maxSeconds = 4 * 3600,
  void Function(int sec, DateTime now)? onSecond,
}) {
  var sec = 0;
  final runner = SimulatedRunner(speedFor: () => speed(sec), wobble: 0);
  final events = <RunEvent>[];
  e.start(t0);
  e.onLocation(runner.next(t0));
  events.addAll(e.takeEvents());
  for (sec = 1; sec <= maxSeconds && e.state != RunState.finished; sec++) {
    final now = t0.add(Duration(seconds: sec));
    onSecond?.call(sec, now);
    if (sec % fixEvery == 0) e.onLocation(runner.next(now));
    e.tick(now);
    events.addAll(e.takeEvents());
  }
  return events;
}

Workout w(List<WorkoutItem> items) => Workout(name: 'Test', items: items);

void main() {
  test('distance and time steps end exactly, laps are recorded', () {
    final e = RunEngine(
      workout: w([
        RepeatBlock(count: 2, items: [
          WorkoutStep.distance(StepType.fast, 400),
          WorkoutStep.time(StepType.jog, 60),
        ]),
      ]),
    );
    // 4 m/s everywhere -> 400 m takes exactly 100 s.
    final events = drive(e, speed: (_) => 4);

    expect(e.state, RunState.finished);
    expect(e.laps.length, 4);
    expect(e.laps[0].meters, closeTo(400, 0.01));
    expect(e.laps[0].active.inMilliseconds / 1000, closeTo(100, 0.01));
    expect(e.laps[1].active.inMilliseconds / 1000, closeTo(60, 0.01));
    expect(e.laps[1].meters, closeTo(240, 0.01));
    expect(e.laps[2].meters, closeTo(400, 0.01));
    expect(e.totalMeters, closeTo(1280, 0.01));
    expect(e.totalActive.inMilliseconds / 1000, closeTo(320, 0.01));
    expect(e.laps.every((l) => !l.skipped), isTrue);

    expect(events.whereType<StepStarted>().map((s) => s.index), [0, 1, 2, 3]);
    expect(events.whereType<WorkoutFinished>().length, 1);
    // 3-2-1 countdown before every step end.
    expect(events.whereType<Countdown>().map((c) => c.secondsLeft),
        [3, 2, 1, 3, 2, 1, 3, 2, 1, 3, 2, 1]);
  });

  test('coarse GPS: the overshoot goes into the next step', () {
    final e = RunEngine(
      workout: w([
        WorkoutStep.distance(StepType.fast, 410),
        WorkoutStep.distance(StepType.jog, 200),
      ]),
    );
    drive(e, speed: (_) => 4, fixEvery: 5);
    expect(e.laps[0].meters, closeTo(410, 0.01));
    expect(e.laps[0].active.inMilliseconds / 1000, closeTo(102.5, 0.01));
    expect(e.laps[1].meters, closeTo(200, 0.01));
  });

  test('manual pause: time and distance stop counting', () {
    final e = RunEngine(workout: w([WorkoutStep.time(StepType.easy, 300)]));
    drive(e,
        speed: (_) => 3,
        onSecond: (sec, now) {
          if (sec == 50) e.pause(now);
          if (sec == 80) e.resume(now);
        });
    // 300 s of running take 330 s because of the 30 s pause.
    expect(e.endTime!.difference(t0).inSeconds, 330);
    expect(e.totalActive.inSeconds, 300);
    // Distance while paused is not counted.
    expect(e.totalMeters, closeTo(900, 3.5));
  });

  test('auto-pause when standing, auto-resume when running again', () {
    final e = RunEngine(
      workout: w([WorkoutStep.time(StepType.easy, 180)]),
      autoPause: true,
    );
    final events = drive(e, speed: (sec) => (sec > 60 && sec <= 100) ? 0 : 3);
    final paused = events.whereType<AutoPaused>().length;
    final resumed = events.whereType<AutoResumed>().length;
    expect(paused, 1);
    expect(resumed, 1);
    // Standing for 40 s; most of it is not counted as running time.
    final elapsed = e.endTime!.difference(t0).inSeconds;
    expect(elapsed - 180, greaterThan(25));
  });

  test('no auto-pause during rest steps', () {
    final e = RunEngine(
      workout: w([
        WorkoutStep.time(StepType.rest, 60),
        WorkoutStep.time(StepType.easy, 30),
      ]),
      autoPause: true,
    );
    final events = drive(e, speed: (sec) => sec <= 60 ? 0 : 3);
    expect(events.whereType<AutoPaused>(), isEmpty);
    expect(e.laps[0].active.inSeconds, 60);
  });

  test('pace warnings: too slow, rate-limited; none when on target', () {
    Workout oneKm() => w([
          WorkoutStep.distance(StepType.fast, 1000,
              pace: PaceRange.around(300)), // 4:55–5:05
        ]);

    final slow = RunEngine(workout: oneKm());
    final events = drive(slow, speed: (_) => 3.0); // 5:33 /km
    final warnings = events.whereType<PaceWarning>().toList();
    expect(warnings, isNotEmpty);
    expect(warnings.every((w) => !w.tooFast), isTrue);
    expect(warnings.first.pace, closeTo(333.3, 1));
    // 333 s step, first warning after 20 + 8 s, then every 40 s at most.
    expect(warnings.length, inInclusiveRange(6, 8));

    final fast = RunEngine(workout: oneKm());
    final fastWarnings =
        drive(fast, speed: (_) => 4.0).whereType<PaceWarning>().toList();
    expect(fastWarnings, isNotEmpty);
    expect(fastWarnings.first.tooFast, isTrue);

    final ok = RunEngine(workout: oneKm());
    expect(
        drive(ok, speed: (_) => 1000 / 300).whereType<PaceWarning>(), isEmpty);
  });

  test('manual step waits for Next', () {
    final e = RunEngine(
      workout: w([
        WorkoutStep.manual(StepType.rest, name: 'Walk back'),
        WorkoutStep.time(StepType.easy, 30),
      ]),
    );
    drive(e,
        speed: (_) => 1,
        onSecond: (sec, now) {
          if (sec == 100) {
            expect(e.index, 0);
            expect(e.currentEndsAutomatically, isFalse);
            e.skip(now);
          }
        });
    expect(e.laps[0].skipped, isTrue);
    expect(e.laps[0].active.inSeconds, 100);
    expect(e.laps[1].active.inSeconds, 30);
  });

  test('treadmill mode: no distance, distance steps need Next', () {
    final e = RunEngine(
      workout: w([
        WorkoutStep.distance(StepType.fast, 400),
        WorkoutStep.time(StepType.jog, 60),
      ]),
      useGps: false,
    );
    drive(e,
        speed: (_) => 4,
        onSecond: (sec, now) {
          if (sec == 200) {
            expect(e.index, 0, reason: 'distance step must not end by itself');
            e.skip(now);
          }
        });
    expect(e.state, RunState.finished);
    expect(e.totalMeters, 0);
    expect(e.track, isEmpty);
    expect(e.laps[1].active.inSeconds, 60);
  });

  test('bad GPS fixes are ignored', () {
    final e = RunEngine(workout: w([WorkoutStep.time(StepType.easy, 600)]));
    e.start(t0);
    e.onLocation(LocationSample(time: t0, lat: 48.2, lon: 16.4));
    // 1 km jump in one second: ignored.
    final (jLat, jLon) = moveEast(48.2, 16.4, 1000);
    e.onLocation(LocationSample(
        time: t0.add(const Duration(seconds: 1)), lat: jLat, lon: jLon));
    // Inaccurate fix: ignored.
    final (iLat, iLon) = moveEast(48.2, 16.4, 5);
    e.onLocation(LocationSample(
        time: t0.add(const Duration(seconds: 2)),
        lat: iLat,
        lon: iLon,
        accuracy: 80));
    // Good fix 12 m away (running at 4 m/s).
    final (gLat, gLon) = moveEast(48.2, 16.4, 12);
    e.onLocation(LocationSample(
        time: t0.add(const Duration(seconds: 3)), lat: gLat, lon: gLon));
    expect(e.totalMeters, closeTo(12, 0.01));
    expect(e.track.length, 2);
  });

  test('ending early keeps a partial lap', () {
    final e =
        RunEngine(workout: w([WorkoutStep.distance(StepType.easy, 5000)]));
    final events = drive(e,
        speed: (_) => 3,
        onSecond: (sec, now) {
          if (sec == 120) e.finish(now);
        });
    expect(events.whereType<WorkoutFinished>().length, 1);
    expect(e.laps.single.skipped, isTrue);
    // Last GPS fix before ending was at 119 s.
    expect(e.laps.single.meters, closeTo(357, 0.5));
  });

  test('whole 6 × 400 m template at target paces', () {
    final workout =
        builtInTemplates.firstWhere((t) => t.title == '6 × 400 m').build();
    late RunEngine e;
    e = RunEngine(workout: workout);
    double speed(int _) {
      final s = e.current.step;
      final pace = s.pace?.middle ?? defaultPaceFor[s.type]!.toDouble();
      return 1000 / pace;
    }

    final events = drive(e, speed: speed);
    expect(e.state, RunState.finished);
    expect(e.laps.length, 14);
    expect(
        e.laps
            .where((l) => l.step.step.type == StepType.fast)
            .every((l) => l.hitTarget == true),
        isTrue);
    expect(events.whereType<PaceWarning>(), isEmpty);
    final est = workout.estimate();
    expect(e.totalMeters, closeTo(est.meters, est.meters * 0.01));
    expect(e.totalActive.inSeconds, closeTo(est.seconds, est.seconds * 0.01));
  });
  // --- Fixes from the independent review -----------------------------------

  test('cached fix from before the start adds no phantom distance', () {
    final e =
        RunEngine(workout: w([WorkoutStep.distance(StepType.easy, 5000)]));
    e.start(t0);
    // iOS hands out a 10-minute-old position 800 m away first.
    final (oLat, oLon) = moveEast(48.2, 16.4, -800);
    e.onLocation(LocationSample(
        time: t0.subtract(const Duration(minutes: 10)), lat: oLat, lon: oLon));
    e.onLocation(LocationSample(time: t0, lat: 48.2, lon: 16.4));
    final (lat, lon) = moveEast(48.2, 16.4, 8);
    e.onLocation(LocationSample(
        time: t0.add(const Duration(seconds: 2)), lat: lat, lon: lon));
    expect(e.totalMeters, closeTo(8, 0.01));
  });

  test('GPS gap (bridge) does not auto-pause and keeps the distance', () {
    final e = RunEngine(
      workout: w([WorkoutStep.distance(StepType.fast, 1000)]),
      autoPause: true,
    );
    var sec = 0;
    final runner = SimulatedRunner(speedFor: () => 4, wobble: 0);
    final events = <RunEvent>[];
    e.start(t0);
    e.onLocation(runner.next(t0));
    for (sec = 1; sec <= 400 && e.state != RunState.finished; sec++) {
      final now = t0.add(Duration(seconds: sec));
      final sample = runner.next(now); // runner keeps moving
      final inGap = sec > 100 && sec <= 115; // 15 s without GPS
      if (!inGap) e.onLocation(sample);
      e.tick(now);
      events.addAll(e.takeEvents());
    }
    expect(events.whereType<AutoPaused>(), isEmpty);
    expect(e.laps.single.meters, closeTo(1000, 0.01));
    // 1000 m at 4 m/s = 250 s, not more.
    expect(e.laps.single.active.inMilliseconds / 1000, closeTo(250, 0.01));
  });

  test('no pace warning right after resuming', () {
    final e = RunEngine(
      workout: w([
        WorkoutStep.distance(StepType.fast, 2000, pace: PaceRange.around(250)),
      ]),
      autoPause: true,
    );
    // On target (4:10 = 4 m/s), with a 30 s stop in the middle.
    final events = drive(e, speed: (sec) => (sec > 100 && sec <= 130) ? 0 : 4);
    expect(events.whereType<AutoPaused>().length, 1);
    expect(events.whereType<AutoResumed>().length, 1);
    expect(events.whereType<PaceWarning>(), isEmpty);
  });

  test('standing still: GPS jitter is not counted as distance', () {
    final e = RunEngine(workout: w([WorkoutStep.time(StepType.rest, 180)]));
    e.start(t0);
    for (var sec = 0; sec <= 180; sec++) {
      // Position wanders ±2 m around the same spot.
      final (lat, lon) = moveEast(48.2, 16.4, (sec % 4 - 1.5) * 1.3);
      final now = t0.add(Duration(seconds: sec));
      e.onLocation(LocationSample(time: now, lat: lat, lon: lon, accuracy: 6));
      e.tick(now);
    }
    expect(e.state, RunState.finished);
    expect(e.totalMeters, lessThan(5));
  });

  test('slow walking still adds up despite the jitter filter', () {
    final e = RunEngine(workout: w([WorkoutStep.time(StepType.rest, 100)]));
    // 0.4 m/s: each 1 s move is below the jitter limit, but it accumulates
    // (counted in chunks of the 5 m GPS accuracy).
    drive(e, speed: (_) => 0.4);
    expect(e.totalMeters, inInclusiveRange(35, 40));
  });

  test('no pace warnings in the last seconds of a step', () {
    final e = RunEngine(
      workout: w([
        WorkoutStep.distance(StepType.fast, 140, pace: PaceRange.around(300)),
      ]),
    );
    // Too slow from the start; the step lasts ~33 s, warnings could only come
    // after 28 s, which is inside the quiet time before the end.
    final events = drive(e, speed: (_) => 4.2);
    expect(events.whereType<PaceWarning>(), isEmpty);
  });
}
