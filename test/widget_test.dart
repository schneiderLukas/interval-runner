import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interval_runner/data/settings.dart';
import 'package:interval_runner/data/workout_repository.dart';
import 'package:interval_runner/calendar/training_plan.dart';
import 'package:interval_runner/main.dart';
import 'package:interval_runner/strava/strava_client.dart';
import 'package:interval_runner/strava/upload_queue.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<WorkoutRepository> _freshRepo() async {
  SharedPreferences.setMockInitialValues({});
  return WorkoutRepository.open();
}

Future<IntervalRunnerApp> _app(WorkoutRepository repo) async {
  final strava = StravaClient(store: MemoryCredentialStore());
  final settings = await AppSettings.open();
  return IntervalRunnerApp(
    repo: repo,
    settings: settings,
    plan: TrainingPlan(source: DemoCalendarSource(), settings: settings),
    strava: strava,
    uploads: UploadQueue(store: MemoryPendingStore(), strava: strava),
  );
}

void main() {
  testWidgets('small iPhone, big text: today card scrolls, no overflow',
      (tester) async {
    tester.view.physicalSize = const Size(320 * 2, 568 * 2);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    SharedPreferences.setMockInitialValues({
      'settings.trainingCalendarId': 'demo',
      'settings.trainingCalendarName': 'Training',
    });
    final repo = await WorkoutRepository.open();
    final app = await _app(repo);
    await app.plan.refresh();
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('today-start')), findsOneWidget);
    await tester.scrollUntilVisible(find.text('No workouts yet'), 200);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty state, then create from template', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final repo = await _freshRepo();
    await tester.pumpWidget(await _app(repo));
    expect(find.text('No workouts yet'), findsOneWidget);

    await tester.tap(find.byKey(const Key('new-workout')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('template-6 × 400 m')));
    await tester.pumpAndSettle();

    // Editor opened with the template, saved in the repo.
    expect(find.text('Edit workout'), findsOneWidget);
    expect(find.text('Fast · 400 m'), findsOneWidget);
    expect(find.text('6×'), findsOneWidget);
    expect(repo.workouts.single.name, '6 × 400 m');

    // Increase repeats to 7 and check it persists.
    final block = repo.workouts.single.items[1];
    await tester.tap(find.byKey(Key('plus-${block.id}')));
    await tester.pumpAndSettle();
    expect(find.text('7×'), findsOneWidget);
    expect(repo.workouts.single.flatten().length, 1 + 7 * 2 + 1);

    // Data survives an app restart.
    final reopened = await WorkoutRepository.open();
    expect(reopened.workouts.single.flatten().length, 16);
  });

  testWidgets('add a time step with a pace target', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final repo = await _freshRepo();
    await tester.pumpWidget(await _app(repo));
    await tester.tap(find.byKey(const Key('new-workout')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-empty')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('add-step')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Time'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('time')), '4:00');
    await tester.tap(find.byKey(const Key('pace-switch')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pace-from')), '4:50');
    await tester.enterText(find.byKey(const Key('pace-to')), '5:00');
    await tester.ensureVisible(find.byKey(const Key('save-step')));
    await tester.tap(find.byKey(const Key('save-step')));
    await tester.pumpAndSettle();

    expect(find.text('Fast · 4:00'), findsOneWidget);
    expect(find.text('4:50–5:00 /km'), findsOneWidget);
    final step = repo.workouts.single.flatten().single.step;
    expect(step.value, 240);
    expect(step.pace!.fastest, 290);
  });

  testWidgets('invalid distance shows an error', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final repo = await _freshRepo();
    await tester.pumpWidget(await _app(repo));
    await tester.tap(find.byKey(const Key('new-workout')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-empty')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-step')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('meters')), 'abc');
    await tester.ensureVisible(find.byKey(const Key('save-step')));
    await tester.tap(find.byKey(const Key('save-step')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Enter a distance'), findsOneWidget);
    expect(repo.workouts.single.items, isEmpty);
  });
}
