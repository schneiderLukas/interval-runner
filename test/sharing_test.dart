import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interval_runner/data/settings.dart';
import 'package:interval_runner/data/workout_repository.dart';
import 'package:interval_runner/models/templates.dart';
import 'package:interval_runner/models/workout.dart';
import 'package:interval_runner/sharing/workout_share.dart';
import 'package:interval_runner/ui/home_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The steps as JSON, without the random ids.
String stepsOf(Workout w) =>
    jsonEncode([for (final i in w.items) _noIds(i.toJson())]);

Object? _noIds(Object? j) => switch (j) {
      Map() => {
          for (final e in j.entries)
            if (e.key != 'id') e.key: _noIds(e.value)
        },
      List() => [for (final x in j) _noIds(x)],
      _ => j,
    };

void main() {
  group('share text', () {
    test('all templates come back exactly', () {
      for (final t in builtInTemplates) {
        final w = t.build();
        final back = workoutFromText(shareText(w));
        expect(back, isNotNull, reason: t.title);
        expect(back!.name, w.name, reason: t.title);
        expect(stepsOf(back), stepsOf(w), reason: shareText(w));
      }
    });

    test('odd values, names, manual steps and nested repeats', () {
      final w = Workout(name: 'Pyramid, hills', items: [
        WorkoutStep.time(StepType.warmUp, 600),
        WorkoutStep.time(StepType.fast, 90,
            pace: const PaceRange(290, 300), name: 'Hill'),
        WorkoutStep.time(StepType.rest, 45),
        WorkoutStep.distance(StepType.fast, 1250),
        WorkoutStep.distance(StepType.easy, 1500, name: 'Race pace, easy'),
        RepeatBlock(count: 3, items: [
          RepeatBlock(count: 2, items: [
            WorkoutStep.distance(StepType.fast, 80, name: 'Stride'),
            WorkoutStep.manual(StepType.rest, name: 'Walk back'),
          ]),
          WorkoutStep.time(StepType.jog, 150),
        ]),
        WorkoutStep.manual(StepType.coolDown),
      ]);
      final text = shareText(w);
      expect(text, contains('1:30 fast @4:50-5:00 "Hill"'));
      expect(text, contains('3x(2x(80m fast "Stride", rest "Walk back")'));
      final back = workoutFromText(text)!;
      expect(back.name, 'Pyramid, hills');
      // The comma in the step name is the only thing that changes.
      final expected =
          stepsOf(w).replaceFirst('Race pace, easy', 'Race pace  easy');
      expect(stepsOf(back), expected);
    });

    test('pasted with chat noise and curly quotes', () {
      final w = workoutFromText('Lukas: try this one!\n'
          '\n'
          '6 × 400 m\n'
          'Workout: 15min warmup; 6x(400m fast @4:55-5:05 “Rep”, 200m jog); '
          '10min cooldown\n'
          '\n'
          'Interval Runner: copy this message …');
      expect(w!.name, '6 × 400 m');
      expect(w.flatten().length, 14);
      expect(w.flatten()[1].step.name, 'Rep');
    });

    test('no workout line, or a broken one: nothing', () {
      expect(workoutFromText('Hi! Run tomorrow?'), isNull);
      expect(workoutFromText('X\nWorkout: 6x(400m fast'), isNull);
      expect(workoutFromText('Workout: 5km easy')!.name, 'Shared workout');
    });
  });

  group('buttons', () {
    late WorkoutRepository repo;
    late AppSettings settings;
    String? clipboard;

    Future<void> setUpApp(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      repo = await WorkoutRepository.open();
      settings = await AppSettings.open();
      clipboard = null;
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String?;
        }
        if (call.method == 'Clipboard.getData') return {'text': clipboard};
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.pumpWidget(
          MaterialApp(home: HomeScreen(repo: repo, settings: settings)));
    }

    testWidgets('Share copies the text; Paste workout imports it',
        (tester) async {
      await setUpApp(tester);
      final w = builtInTemplates.firstWhere((t) => t.title == '6 × 400 m');
      await repo.upsert(w.build());
      await tester.pumpAndSettle();

      final sheet = <String>[];
      var sheetWorks = true;
      final original = shareTextSheet;
      shareTextSheet = (text, subject) async {
        sheet.add(text);
        return sheetWorks;
      };
      addTearDown(() => shareTextSheet = original);
      const copied = 'Workout copied. Paste it into a message.';

      Future<void> share() async {
        await tester.tap(find.byType(PopupMenuButton<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Share'));
        await tester.pumpAndSettle();
      }

      await share();
      expect(sheet.single,
          startsWith('6 × 400 m\nWorkout: 15min warmup @6:30-7:00; 6x('));
      expect(clipboard, sheet.single);
      expect(find.text(copied), findsNothing);

      // No share sheet (browser): the message says it was copied.
      sheetWorks = false;
      await share();
      expect(find.text(copied), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(HomeScreen)))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();

      // A friend (here: the same phone) pastes it.
      await repo.delete(repo.workouts.single.id);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('new-workout')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('new-paste')));
      await tester.pumpAndSettle();
      expect(find.text('Edit workout'), findsOneWidget);
      expect(repo.workouts.single.flatten().length, 14);
    });

    testWidgets('Paste with nothing useful says what to do', (tester) async {
      await setUpApp(tester);
      clipboard = 'See you at 6!';
      await tester.tap(find.byKey(const Key('new-workout')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('new-paste')));
      await tester.pumpAndSettle();
      expect(find.textContaining('No workout found'), findsOneWidget);
      expect(repo.workouts, isEmpty);
    });
  });
}
