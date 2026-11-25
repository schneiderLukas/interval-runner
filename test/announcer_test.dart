import 'package:flutter_test/flutter_test.dart';
import 'package:interval_runner/models/templates.dart';
import 'package:interval_runner/models/workout.dart';
import 'package:interval_runner/run/announcer.dart';
import 'package:interval_runner/run/run_engine.dart';

String spoken(List<Cue> cues) =>
    cues.where((c) => c.kind == CueKind.speak).map((c) => c.text).join(' | ');

void main() {
  test('spoken units', () {
    expect(spokenDistance(400), '400 meters');
    expect(spokenDistance(1000), '1 kilometer');
    expect(spokenDistance(1500), '1.5 kilometers');
    expect(spokenDistance(6800), '6.8 kilometers');
    expect(spokenDuration(45), '45 seconds');
    expect(spokenDuration(60), '1 minute');
    expect(spokenDuration(90), '1 minute 30 seconds');
    expect(spokenDuration(900), '15 minutes');
    expect(spokenDuration(3725), '1 hour 2 minutes');
    expect(spokenPace(295), '4 55');
    expect(spokenPace(305), '5 oh 5');
    expect(spokenPace(420), '7 flat');
  });

  test('step announcements for 6 × 400 m', () {
    final flat = builtInTemplates
        .firstWhere((t) => t.title == '6 × 400 m')
        .build()
        .flatten();
    List<Cue> start(int i) =>
        cuesFor(StepStarted(i, flat[i], i > 0 ? flat[i - 1] : null),
            workoutName: '6 × 400 m', useGps: true);

    expect(start(0).first.kind, CueKind.beepGo);
    expect(spoken(start(0)),
        'Starting 6 × 400 m. Warm-up, 15 minutes. Target 6 30 to 7 flat.');
    expect(spoken(start(1)),
        'Rep 1 of 6. Fast, 400 meters. Target 4 55 to 5 oh 5.');
    expect(spoken(start(2)), 'Jog, 200 meters.'); // same rep: no rep number
    expect(spoken(start(3)), startsWith('Rep 2 of 6. Fast'));
    expect(spoken(start(13)), 'Cool-down, 10 minutes. Target 6 30 to 7 flat.');
  });

  test('manual, treadmill and nested sets', () {
    final strideWalk = Workout(name: 'x', items: [
      RepeatBlock(count: 3, items: [
        RepeatBlock(count: 2, items: [
          WorkoutStep.distance(StepType.fast, 80, name: 'Stride'),
          WorkoutStep.manual(StepType.rest, name: 'Walk back'),
        ]),
      ]),
    ]).flatten();
    expect(
        spoken(cuesFor(StepStarted(0, strideWalk[0], null),
            workoutName: 'x', useGps: false)),
        'Starting x. Set 1 of 3, rep 1 of 2. Stride, 80 meters. Tap next when done.');
    expect(
        spoken(cuesFor(StepStarted(1, strideWalk[1], strideWalk[0]),
            workoutName: 'x', useGps: true)),
        'Walk back. Tap next when ready.');
  });

  test('pace warnings, pauses, finish', () {
    final target = PaceRange.around(300);
    expect(
        spoken(cuesFor(PaceWarning(tooFast: false, pace: 320, target: target),
            workoutName: 'x', useGps: true)),
        'Speed up. Pace 5 20.');
    expect(
        spoken(cuesFor(PaceWarning(tooFast: true, pace: 280, target: target),
            workoutName: 'x', useGps: true)),
        'Slow down. Pace 4 40.');
    expect(
        cuesFor(const Countdown(2), workoutName: 'x', useGps: true).single.kind,
        CueKind.beep);
    expect(spoken(cuesFor(const AutoPaused(), workoutName: 'x', useGps: true)),
        'Paused.');

    final result = RunResult(
      workoutName: 'x',
      start: DateTime(2026),
      end: DateTime(2026),
      laps: const [],
      track: const [],
      meters: 7300,
      active: const Duration(minutes: 45, seconds: 12),
      usedGps: true,
    );
    expect(
        spoken(
            cuesFor(WorkoutFinished(result), workoutName: 'x', useGps: true)),
        'Workout complete. 7.3 kilometers in 45 minutes 12 seconds.');
  });
}
