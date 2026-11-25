import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interval_runner/calendar/training_plan.dart';
import 'package:interval_runner/data/settings.dart';
import 'package:interval_runner/data/workout_repository.dart';
import 'package:interval_runner/services.dart';
import 'package:interval_runner/strava/strava_client.dart';
import 'package:interval_runner/strava/upload_queue.dart';
import 'package:interval_runner/ui/settings_screen.dart';
import 'package:interval_runner/ui/today_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

final now = DateTime(2026, 11, 24, 12); // a Tuesday

class FakeCalendar implements CalendarSource {
  FakeCalendar(this.runs, {this.access = true});
  List<PlannedRun> runs;
  bool access;
  bool grantOnRequest = false;
  int requests = 0;
  String trainingId = 'train';
  Object? fail;

  @override
  Future<bool> requestAccess() async {
    requests++;
    if (grantOnRequest) access = true;
    return access;
  }

  @override
  Future<bool> hasAccess() async => access;

  @override
  Future<List<CalendarInfo>> calendars() async => [
        const CalendarInfo('home', 'Privat', 'iCloud'),
        const CalendarInfo('lj', 'Landjugend', 'Google'),
        if (trainingId.isNotEmpty)
          CalendarInfo(trainingId, 'Training', 'Google'),
      ];

  @override
  Future<List<PlannedRun>> events(
      String calendarId, DateTime from, DateTime to) async {
    if (fail != null) throw fail!;
    return calendarId == trainingId
        ? runs
            .where((r) => !r.start.isBefore(from) && r.start.isBefore(to))
            .toList()
        : [];
  }
}

PlannedRun intervals(DateTime at) => PlannedRun(
    title: '🏃 Intervalle: 6×400 m',
    start: at,
    description: '- 15 min einlaufen locker\n'
        '- 6× 400 m schnell (~5:00 min/km), dazwischen 200 m traben\n'
        '- 10 min auslaufen');

Future<AppSettings> settingsWith({String? calendar}) async {
  SharedPreferences.setMockInitialValues({
    if (calendar != null) 'settings.trainingCalendarId': calendar,
    if (calendar != null) 'settings.trainingCalendarName': 'Training',
  });
  return AppSettings.open();
}

void phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  group('TrainingPlan', () {
    test('not set up until a calendar is chosen', () async {
      final plan = TrainingPlan(
          source: FakeCalendar([]),
          settings: await settingsWith(),
          now: () => now);
      await plan.refresh();
      expect(plan.state, PlanState.notSetUp);
    });

    test("today's run, strength sessions ignored, next run", () async {
      final cal = FakeCalendar([
        intervals(DateTime(2026, 11, 24, 18)),
        PlannedRun(
            title: '💪 Kraft: Heimworkout 45 min',
            start: DateTime(2026, 11, 25, 18)),
        PlannedRun(
            title: '🏃 Langer Lauf: 8 km locker',
            start: DateTime(2026, 11, 28, 9),
            description: '8 km locker (6:30–7:00 min/km).'),
        PlannedRun(
            title: '🏃 Old run', start: DateTime(2026, 11, 22, 14)), // past
      ]);
      final plan = TrainingPlan(
          source: cal,
          settings: await settingsWith(calendar: 'train'),
          now: () => now);
      await plan.refresh();
      expect(plan.state, PlanState.ready);
      expect(plan.today.single.name, 'Intervalle: 6×400 m');
      expect(plan.today.single.parsed!.workout.flatten().length, 14);
      expect(plan.next!.name, 'Langer Lauf: 8 km locker');
    });

    test('access denied', () async {
      final plan = TrainingPlan(
          source: FakeCalendar([], access: false),
          settings: await settingsWith(calendar: 'train'),
          now: () => now);
      await plan.refresh();
      expect(plan.state, PlanState.noAccess);
    });

    test('calendar got a new id: found again by its name', () async {
      final cal = FakeCalendar([intervals(DateTime(2026, 11, 24, 18))])
        ..trainingId = 'train-new';
      final settings = await settingsWith(calendar: 'train');
      final plan =
          TrainingPlan(source: cal, settings: settings, now: () => now);
      await plan.refresh();
      expect(plan.state, PlanState.ready);
      expect(plan.today, hasLength(1));
      expect(settings.trainingCalendarId, 'train-new');
    });

    test('calendar gone: says so instead of "nothing planned"', () async {
      final cal = FakeCalendar([])..trainingId = '';
      final plan = TrainingPlan(
          source: cal,
          settings: await settingsWith(calendar: 'train'),
          now: () => now);
      await plan.refresh();
      expect(plan.state, PlanState.calendarMissing);
    });

    test('read errors are shown', () async {
      final cal = FakeCalendar([])..fail = Exception('Reading events failed');
      final plan = TrainingPlan(
          source: cal,
          settings: await settingsWith(calendar: 'train'),
          now: () => now);
      await plan.refresh();
      expect(plan.state, PlanState.error);
      expect(plan.error, contains('Reading events failed'));
    });

    test('"Try again" asks for access again', () async {
      final cal =
          FakeCalendar([intervals(DateTime(2026, 11, 24, 18))], access: false)
            ..grantOnRequest = true;
      final plan = TrainingPlan(
          source: cal,
          settings: await settingsWith(calendar: 'train'),
          now: () => now);
      await plan.refresh();
      expect(plan.state, PlanState.noAccess);
      await plan.requestAccessAndRefresh();
      expect(cal.requests, 1);
      expect(plan.state, PlanState.ready);
    });

    test('suggests the calendar called Training', () {
      expect(
          suggestTrainingCalendar(const [
            CalendarInfo('a', 'Privat'),
            CalendarInfo('b', 'Training'),
          ])!
              .id,
          'b');
    });
  });

  group('Today card', () {
    Future<(TrainingPlan, WorkoutRepository, AppSettings)> setup(
        List<PlannedRun> runs,
        {String? calendar = 'train'}) async {
      final settings = await settingsWith(calendar: calendar);
      final plan = TrainingPlan(
          source: FakeCalendar(runs), settings: settings, now: () => now);
      await plan.refresh();
      final repo = await WorkoutRepository.open();
      return (plan, repo, settings);
    }

    Widget wrap(Widget child) =>
        MaterialApp(home: Scaffold(body: ListView(children: [child])));

    testWidgets('shows today and starts the run', (tester) async {
      phone(tester);
      final (plan, repo, settings) =
          await setup([intervals(DateTime(2026, 11, 24, 18))]);
      await tester.pumpWidget(wrap(TodayCard(
          plan: plan, repo: repo, settings: settings, openSettings: () {})));

      expect(find.text('Today 18:00'), findsOneWidget);
      expect(find.text('Intervalle: 6×400 m'), findsOneWidget);
      expect(
          find.text('15:00 warm-up · 6 × (400 m fast @5:00, 200 m jog) · '
              '10:00 cool-down'),
          findsOneWidget);

      await tester.tap(find.byKey(const Key('today-start')));
      await tester.pumpAndSettle();
      expect(find.text('Start run'), findsOneWidget); // run options sheet
    });

    testWidgets('"Edit" saves the plan as a workout', (tester) async {
      phone(tester);
      final (plan, repo, settings) =
          await setup([intervals(DateTime(2026, 11, 24, 18))]);
      await tester.pumpWidget(wrap(TodayCard(
          plan: plan, repo: repo, settings: settings, openSettings: () {})));
      await tester.tap(find.byKey(const Key('today-edit')));
      await tester.pumpAndSettle();
      expect(find.text('Edit workout'), findsOneWidget);
      expect(repo.workouts.single.name, 'Intervalle: 6×400 m');
      // Back, Edit again: the same copy, not a second one.
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('today-edit')));
      await tester.pumpAndSettle();
      expect(repo.workouts, hasLength(1));
    });

    testWidgets('unreadable plan offers to pick a workout', (tester) async {
      phone(tester);
      final (plan, repo, settings) = await setup([
        PlannedRun(
            title: '🏃 Lauf nach Gefühl',
            start: DateTime(2026, 11, 24, 18),
            description: 'Einfach genießen!'),
      ]);
      await tester.pumpWidget(wrap(TodayCard(
          plan: plan, repo: repo, settings: settings, openSettings: () {})));
      expect(
          find.text("Couldn't read the steps of this plan."), findsOneWidget);
      await tester.tap(find.byKey(const Key('today-pick')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('6 × 400 m'));
      await tester.pumpAndSettle();
      expect(find.text('Start run'), findsOneWidget);
      expect(find.text('Lauf nach Gefühl'), findsWidgets); // keeps the name
    });

    testWidgets('rest day shows the next run', (tester) async {
      phone(tester);
      final (plan, repo, settings) =
          await setup([intervals(DateTime(2026, 11, 26, 18))]);
      await tester.pumpWidget(wrap(TodayCard(
          plan: plan, repo: repo, settings: settings, openSettings: () {})));
      expect(find.text('No run planned today'), findsOneWidget);
      expect(
          find.text('Next: Thu 26 Nov · Intervalle: 6×400 m'), findsOneWidget);
    });

    testWidgets('not set up: button opens settings', (tester) async {
      phone(tester);
      final (plan, repo, settings) = await setup([], calendar: null);
      var opened = false;
      await tester.pumpWidget(wrap(TodayCard(
          plan: plan,
          repo: repo,
          settings: settings,
          openSettings: () => opened = true)));
      await tester.tap(find.byKey(const Key('today-set-up')));
      expect(opened, isTrue);
    });
  });

  testWidgets('settings: choose the training calendar', (tester) async {
    phone(tester);
    final settings = await settingsWith();
    final cal = FakeCalendar([intervals(DateTime(2026, 11, 24, 18))]);
    final plan = TrainingPlan(source: cal, settings: settings, now: () => now);
    final strava = StravaClient(store: MemoryCredentialStore());
    final uploads = UploadQueue(store: MemoryPendingStore(), strava: strava);
    await tester.pumpWidget(Services(
      strava: strava,
      uploads: uploads,
      plan: plan,
      child: MaterialApp(
          home: SettingsScreen(
              strava: strava,
              uploads: uploads,
              settings: settings,
              plan: plan)),
    ));
    await tester.tap(find.byKey(const Key('calendar-choose')));
    await tester.pumpAndSettle();
    // "Training" is suggested first.
    final options = tester
        .widgetList<SimpleDialogOption>(find.byType(SimpleDialogOption))
        .map((o) => (o.key as ValueKey<String>).value)
        .toList();
    expect(options.first, 'calendar-train');
    await tester.tap(find.byKey(const Key('calendar-train')));
    await tester.pumpAndSettle();
    expect(find.text('Reading from "Training"'), findsOneWidget);
    expect(settings.trainingCalendarId, 'train');
    expect(plan.today.single.name, 'Intervalle: 6×400 m');
    uploads.dispose();
  });

  test('day format', () {
    expect(formatDay(DateTime(2026, 12, 2)), 'Wed 2 Dec');
  });
}
