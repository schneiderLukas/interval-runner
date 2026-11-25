import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:interval_runner/models/templates.dart';
import 'package:interval_runner/models/workout.dart';
import 'package:interval_runner/util/format.dart';

void main() {
  group('flatten', () {
    test('expands nested repeats in order with rep labels', () {
      // 3 × ( 2 × [400 m fast, 200 m jog] , 3 min rest )
      final w = Workout(name: 't', items: [
        WorkoutStep.time(StepType.warmUp, 600),
        RepeatBlock(count: 3, items: [
          RepeatBlock(count: 2, items: [
            WorkoutStep.distance(StepType.fast, 400),
            WorkoutStep.distance(StepType.jog, 200),
          ]),
          WorkoutStep.time(StepType.rest, 180),
        ]),
        WorkoutStep.time(StepType.coolDown, 600),
      ]);

      final flat = w.flatten();
      // 1 + 3 * (2*2 + 1) + 1
      expect(flat.length, 17);
      expect(flat.first.step.type, StepType.warmUp);
      expect(flat.first.repeatLabel, '');
      expect(flat[1].step.type, StepType.fast);
      expect(flat[1].repeatLabel, 'Set 1/3 · Rep 1/2');
      expect(flat[4].step.type, StepType.jog);
      expect(flat[4].repeatLabel, 'Set 1/3 · Rep 2/2');
      expect(flat[5].step.type, StepType.rest);
      expect(flat[5].repeatLabel, 'Rep 1/3');
      expect(flat[16].step.type, StepType.coolDown);
    });
  });

  group('estimate', () {
    test('uses pace target, then default pace', () {
      final w = Workout(name: 't', items: [
        // 1 km at 5:00 -> 300 s
        WorkoutStep.distance(StepType.fast, 1000,
            pace: const PaceRange(295, 305)),
        // 2 min jog at default 7:00 -> 120 s, 285.7 m
        WorkoutStep.time(StepType.jog, 120),
      ]);
      final e = w.estimate();
      expect(e.seconds, closeTo(420, 0.01));
      expect(e.meters, closeTo(1000 + 120 / 420 * 1000, 0.01));
    });

    test('needsGps only with distance steps', () {
      expect(
          Workout(name: 't', items: [WorkoutStep.time(StepType.easy, 60)])
              .needsGps,
          isFalse);
      expect(
          Workout(name: 't', items: [
            RepeatBlock(
                count: 2, items: [WorkoutStep.distance(StepType.fast, 400)])
          ]).needsGps,
          isTrue);
    });
  });

  group('json', () {
    test('round-trips every template unchanged', () {
      for (final t in builtInTemplates) {
        final w = t.build();
        final json = jsonEncode(w.toJson());
        final back = Workout.fromJson(jsonDecode(json) as Map<String, dynamic>);
        expect(jsonEncode(back.toJson()), json, reason: t.title);
      }
    });

    test('copyFresh gives new ids but same content', () {
      final w = builtInTemplates[2].build();
      final c = w.copyFresh();
      expect(c.id, isNot(w.id));
      expect(c.items.first.id, isNot(w.items.first.id));
      expect(c.flatten().map((f) => describeStep(f.step)).toList(),
          w.flatten().map((f) => describeStep(f.step)).toList());
    });
  });

  group('templates (training plan)', () {
    test('there are 8 with unique titles', () {
      expect(builtInTemplates.length, 8);
      expect(builtInTemplates.map((t) => t.title).toSet().length, 8);
    });

    test('6 × 400 m matches the calendar', () {
      final flat = builtInTemplates
          .firstWhere((t) => t.title == '6 × 400 m')
          .build()
          .flatten();
      expect(flat.length, 1 + 6 * 2 + 1);
      expect(describeStep(flat.first.step),
          'Warm-up · 15:00 · 6:30–7:00 /km');
      expect(describeStep(flat[1].step), 'Fast · 400 m · 4:55–5:05 /km');
      expect(describeStep(flat[2].step), 'Jog · 200 m');
      expect(flat[11].repeatLabel, 'Rep 6/6');
      expect(describeStep(flat.last.step),
          'Cool-down · 10:00 · 6:30–7:00 /km');
    });

    test('race template ends with 6.8 km at 5:40', () {
      final w = builtInTemplates.last.build();
      final last = w.flatten().last.step;
      expect(last.displayName, 'Race');
      expect(last.value, 6800);
      expect(last.pace!.middle, 340);
    });
  });

  group('format', () {
    test('durations', () {
      expect(formatDuration(5), '0:05');
      expect(formatDuration(125), '2:05');
      expect(formatDuration(3725), '1:02:05');
    });

    test('distances', () {
      expect(formatDistance(400), '400 m');
      expect(formatDistance(1000), '1 km');
      expect(formatDistance(1500), '1.5 km');
      expect(formatDistance(6800), '6.8 km');
      expect(formatDistance(10000), '10 km');
      expect(formatDistance(12500), '12.5 km');
    });

    test('parseMinSec', () {
      expect(parseMinSec('4:55'), 295);
      expect(parseMinSec('5'), 300);
      expect(parseMinSec(' 2:00 '), 120);
      expect(parseMinSec('4:75'), isNull);
      expect(parseMinSec('abc'), isNull);
      expect(parseMinSec(''), isNull);
    });

    test('step count', () {
      expect(formatStepCount(1), '1 step');
      expect(formatStepCount(14), '14 steps');
    });
  });
}
