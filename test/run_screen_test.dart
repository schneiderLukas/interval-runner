import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interval_runner/models/workout.dart';
import 'package:interval_runner/run/announcer.dart';
import 'package:interval_runner/run/cue_player.dart';
import 'package:interval_runner/run/geo.dart';
import 'package:interval_runner/run/run_controller.dart';
import 'package:interval_runner/run/sources.dart';
import 'package:interval_runner/strava/strava_client.dart';
import 'package:interval_runner/strava/upload_queue.dart';
import 'package:interval_runner/ui/run_screen.dart';

/// GPS source the test feeds by hand.
class FakeLocation implements LocationSource {
  final _c = StreamController<LocationSample>.broadcast();
  void add(LocationSample s) => _c.add(s);
  @override
  Stream<LocationSample> get samples => _c.stream;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

void main() {
  testWidgets('run screen goes through steps to the summary', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final workout = Workout(name: 'Mini intervals', items: [
      RepeatBlock(count: 2, items: [
        WorkoutStep.distance(StepType.fast, 100, pace: PaceRange.around(250)),
        WorkoutStep.time(StepType.jog, 20),
      ]),
    ]);
    final clock = ManualClock(DateTime(2026, 12, 1, 18));
    final gps = FakeLocation();
    final cues = RecordingCuePlayer();
    final controller = RunController(
      workout: workout,
      options: const RunOptions(),
      clock: clock,
      location: gps,
      cues: cues,
      tickInterval: const Duration(milliseconds: 100),
    );

    await tester
        .pumpWidget(MaterialApp(home: RunScreen(controller: controller)));
    await tester.pump();
    expect(find.text('FAST'), findsOneWidget);
    expect(find.text('Rep 1/2'), findsOneWidget);
    expect(find.text('100 m'), findsOneWidget);
    expect(find.text('Next: Jog · 0:20'), findsOneWidget);

    // Run east at 4 m/s, one fix per second.
    final runner = SimulatedRunner(speedFor: () => 4, wobble: 0);
    gps.add(runner.next(clock.now()));
    Future<void> second() async {
      clock.advance(const Duration(seconds: 1));
      gps.add(runner.next(clock.now()));
      await tester.pump(const Duration(milliseconds: 100));
    }

    for (var i = 0; i < 10; i++) {
      await second();
    }
    expect(find.text('60 m'), findsOneWidget);

    // Pause and resume.
    await tester.tap(find.byKey(const Key('pause')));
    await tester.pump();
    expect(find.text('PAUSED'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pause')));
    await tester.pump();
    expect(find.text('PAUSED'), findsNothing);

    for (var i = 0; i < 20; i++) {
      await second();
    }
    expect(find.text('JOG'), findsOneWidget);

    // Run until the end; the summary replaces the run screen.
    for (var i = 0; i < 80; i++) {
      await second();
    }
    await tester.pumpAndSettle();
    expect(find.text('Run complete'), findsOneWidget);
    expect(find.textContaining('Fast · Rep 2/2'), findsOneWidget);

    final speech = cues.played
        .where((c) => c.kind == CueKind.speak)
        .map((c) => c.text!)
        .toList();
    expect(speech.first, startsWith('Starting Mini intervals.'));
    expect(speech.last, startsWith('Workout complete.'));
    expect(cues.played.where((c) => c.kind == CueKind.beep).length, 12);

    await tester.tap(find.byKey(const Key('summary-done')));
    await tester.pumpAndSettle();
  });
  testWidgets('workout ending while "End workout?" is open shows the summary',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final clock = ManualClock(DateTime(2026, 12, 1, 18));
    final controller = RunController(
      workout:
          Workout(name: 'Short', items: [WorkoutStep.time(StepType.easy, 10)]),
      options: const RunOptions(treadmill: true),
      clock: clock,
      location: FakeLocation(),
      cues: RecordingCuePlayer(),
      tickInterval: const Duration(milliseconds: 100),
    );
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => RunScreen(controller: controller))),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('end')));
    await tester.pumpAndSettle();
    expect(find.text('End workout?'), findsOneWidget);

    // Time runs out while the dialog is open.
    clock.advance(const Duration(seconds: 11));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('End workout?'), findsNothing);
    expect(find.text('Run complete'), findsOneWidget);

    await tester.tap(find.byKey(const Key('summary-done')));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget); // back home, not a dead screen
  });

  testWidgets('finished run is saved for upload even without any screen',
      (tester) async {
    // Like a locked phone in a pocket: no summary screen gets built.
    final strava = StravaClient(store: MemoryCredentialStore());
    final uploads = UploadQueue(store: MemoryPendingStore(), strava: strava);
    final clock = ManualClock(DateTime(2026, 12, 1, 18));
    final gps = FakeLocation();
    final controller = RunController(
      workout: Workout(name: 'Pocket run', items: [
        WorkoutStep.time(StepType.easy, 90),
      ]),
      options: const RunOptions(),
      clock: clock,
      location: gps,
      cues: RecordingCuePlayer(),
      tickInterval: const Duration(milliseconds: 100),
      uploads: uploads,
    );
    await controller.start();
    final runner = SimulatedRunner(speedFor: () => 3, wobble: 0);
    for (var i = 0; i <= 95; i++) {
      gps.add(runner.next(clock.now()));
      clock.advance(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(controller.savedRun, isNotNull);
    await tester.pump(const Duration(seconds: 1)); // let the save finish
    expect(uploads.items.single.name, 'Pocket run');
    // Not connected to Strava: the run waits on the phone.
    expect(uploads.items.single.state, UploadState.notConnected);
    controller.dispose();
    uploads.dispose();
  });
}
