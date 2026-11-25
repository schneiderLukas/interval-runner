import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interval_runner/models/workout.dart';
import 'package:interval_runner/run/cue_player.dart';
import 'package:interval_runner/run/run_controller.dart';
import 'package:interval_runner/run/run_engine.dart';
import 'package:interval_runner/run/sources.dart';
import 'package:interval_runner/strava/tcx.dart';
import 'package:interval_runner/ui/run_screen.dart';
import 'package:xml/xml.dart';

final t0 = DateTime.utc(2026, 12, 1, 17);

/// Heart rate source the test feeds by hand.
class FakeHeartRate implements HeartRateSource {
  FakeHeartRate({this.mode = HeartRateMode.session, this.fail = false});
  final HeartRateMode mode;
  final bool fail;
  final _c = StreamController<HeartRateReading>.broadcast();
  final _f = StreamController<String>.broadcast();
  int starts = 0, stops = 0;
  bool? indoor;

  void add(int bpm, [DateTime? at]) => _c.add(HeartRateReading(bpm, at));
  void failSession() => _f.add('Another workout started');

  @override
  Stream<HeartRateReading> get readings => _c.stream;

  @override
  Stream<String> get failures => _f.stream;

  @override
  Future<HeartRateMode> start({required bool indoor}) async {
    starts++;
    this.indoor = indoor;
    if (fail) throw Exception('Health not allowed');
    return mode;
  }

  @override
  Future<void> stop() async => stops++;
}

/// 2 × (60 s fast, 30 s jog) without GPS, with a heart rate every 2 s.
RunResult runWithHeartRate() {
  final w = Workout(name: 'HR', items: [
    RepeatBlock(count: 2, items: [
      WorkoutStep.time(StepType.fast, 60),
      WorkoutStep.time(StepType.jog, 30),
    ]),
  ]);
  final e = RunEngine(workout: w, useGps: false)..start(t0);
  for (var s = 1; e.state != RunState.finished; s++) {
    final now = t0.add(Duration(seconds: s));
    if (s.isEven) {
      final fast = e.current.step.type == StepType.fast;
      e.onHeartRate(fast ? 170 + s % 6 : 140, now);
    }
    e.tick(now);
  }
  return e.result;
}

void main() {
  group('engine', () {
    test('per-step average and maximum, current value', () {
      final r = runWithHeartRate();
      expect(r.laps, hasLength(4));
      expect(r.laps[0].avgHeartRate, inInclusiveRange(170, 175));
      expect(r.laps[0].maxHeartRate, 174);
      expect(r.laps[1].avgHeartRate, inInclusiveRange(140, 160));
      expect(r.avgHeartRate, isNotNull);
      expect(r.maxHeartRate, 174);
      expect(r.heartRateAt(t0.add(const Duration(seconds: 31))), isNotNull);
      expect(r.heartRateAt(t0.subtract(const Duration(seconds: 1))), isNull);
    });

    test('ignores nonsense and values before the start or after the end', () {
      final e = RunEngine(
          workout:
              Workout(name: 'x', items: [WorkoutStep.time(StepType.easy, 60)]),
          useGps: false);
      e.onHeartRate(120, t0); // not started yet
      e.start(t0);
      e.onHeartRate(12, t0.add(const Duration(seconds: 1)));
      e.onHeartRate(260, t0.add(const Duration(seconds: 2)));
      e.onHeartRate(130, t0.add(const Duration(seconds: 3)));
      e.onHeartRate(131, t0.add(const Duration(seconds: 2))); // out of order
      expect(e.heartRates.map((h) => h.$2), [130]);
      expect(e.heartRateAt(t0.add(const Duration(seconds: 10))), 130);
      expect(e.heartRateAt(t0.add(const Duration(seconds: 30))), isNull,
          reason: 'older than 15 s');
      e.finish(t0.add(const Duration(seconds: 40)));
      e.onHeartRate(140, t0.add(const Duration(seconds: 41)));
      expect(e.heartRates, hasLength(1));
    });

    test('no heart rate: nothing is shown or written', () {
      final e = RunEngine(
          workout:
              Workout(name: 'x', items: [WorkoutStep.time(StepType.easy, 30)]),
          useGps: false)
        ..start(t0);
      e.tick(t0.add(const Duration(seconds: 31)));
      final r = e.result;
      expect(r.avgHeartRate, isNull);
      expect(r.laps.single.avgHeartRate, isNull);
      expect(buildTcx(r), isNot(contains('HeartRate')));
      expect(buildDescription(r), isNot(contains('♥')));
    });
  });

  test('TCX: heart rate on track points and laps, in schema order', () {
    final r = runWithHeartRate();
    final doc = XmlDocument.parse(buildTcx(r));
    final lap = doc.findAllElements('Lap').first;
    final names = lap.childElements.map((e) => e.name.local).toList();
    expect(
        names.indexOf('AverageHeartRateBpm'), names.indexOf('Intensity') - 2);
    expect(lap.getElement('MaximumHeartRateBpm')!.innerText.trim(), '174');
    final points = doc.findAllElements('Trackpoint').toList();
    final withHr = points.where((p) => p.getElement('HeartRateBpm') != null);
    expect(withHr.length, greaterThan(points.length * 0.8));
    final p = withHr.first;
    final order = p.childElements.map((e) => e.name.local).toList();
    expect(order.last, 'HeartRateBpm');
    expect(buildDescription(r), contains('♥ 17'));
  });

  group('run controller', () {
    final workout = Workout(name: 'Easy', items: [
      WorkoutStep.time(StepType.easy, 120),
    ]);

    testWidgets('heart rate shows on the run screen, session ends at finish',
        (tester) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final clock = ManualClock(t0);
      final hr = FakeHeartRate();
      final c = RunController(
        workout: workout,
        options: const RunOptions(treadmill: true),
        clock: clock,
        cues: RecordingCuePlayer(),
        heartRate: hr,
        tickInterval: const Duration(milliseconds: 100),
      );
      await tester.pumpWidget(MaterialApp(home: RunScreen(controller: c)));
      await tester.pump();
      expect(hr.starts, 1);
      expect(hr.indoor, isTrue);
      expect(find.text('––'), findsOneWidget); // waiting for a value

      clock.advance(const Duration(seconds: 5));
      hr.add(151);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('151'), findsOneWidget);

      // A sample measured 2 s ago keeps its time; one "from the future"
      // (clock skew) is put at now.
      clock.advance(const Duration(seconds: 5));
      hr.add(151, clock.now().subtract(const Duration(seconds: 2)));
      hr.add(151, clock.now().add(const Duration(minutes: 1)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.engine.heartRates.map((h) => h.$1).toList(), [
        t0.add(const Duration(seconds: 5)),
        t0.add(const Duration(seconds: 8)),
        t0.add(const Duration(seconds: 10)),
      ]);

      // The workout session fails: heart rate stays on screen (from other
      // devices' samples), the run goes on.
      hr.failSession();
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.heartRateMode, HeartRateMode.samplesOnly);
      expect(find.byKey(const Key('heart-rate')), findsOneWidget);
      expect(c.engine.state, RunState.running);

      await tester.tap(find.byKey(const Key('end')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-end')));
      await tester.pumpAndSettle();
      expect(find.text('Avg ♥'), findsOneWidget); // summary
      expect(c.engine.state, RunState.finished);
      expect(hr.stops, greaterThanOrEqualTo(1));
      expect(c.engine.result.avgHeartRate, 151);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Health not allowed: the run goes on without heart rate',
        (tester) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final clock = ManualClock(t0);
      final c = RunController(
        workout: workout,
        options: const RunOptions(treadmill: true),
        clock: clock,
        cues: RecordingCuePlayer(),
        heartRate: FakeHeartRate(fail: true),
        tickInterval: const Duration(milliseconds: 100),
      );
      await tester.pumpWidget(MaterialApp(home: RunScreen(controller: c)));
      await tester.pump();
      expect(c.engine.state, RunState.running);
      expect(c.heartRateMode, HeartRateMode.off);
      expect(find.byKey(const Key('heart-rate')), findsNothing);
      await tester.pumpWidget(const SizedBox()); // the screen disposes it
    });

    test('simulated heart rate rises in fast steps', () async {
      final clock = ManualClock(t0);
      var target = 172;
      final sim = SimulatedHeartRate(targetFor: () => target, clock: clock);
      final values = <int>[];
      final sub = sim.readings.listen((r) => values.add(r.bpm));
      await sim.start(indoor: false);
      for (var i = 0; i < 60; i++) {
        clock.advance(const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(milliseconds: 210));
        if (values.length >= 6) break;
      }
      await sim.stop();
      await sub.cancel();
      expect(values, isNotEmpty);
      expect(values.last, greaterThan(values.first));
      target = 0;
    });
  });
}
