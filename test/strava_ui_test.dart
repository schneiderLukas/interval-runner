import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interval_runner/data/settings.dart';
import 'package:interval_runner/strava/export.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:interval_runner/models/workout.dart';
import 'package:interval_runner/run/run_engine.dart';
import 'package:interval_runner/services.dart';
import 'package:interval_runner/strava/strava_client.dart';
import 'package:interval_runner/strava/upload_queue.dart';
import 'package:interval_runner/ui/run_summary_screen.dart';
import 'package:interval_runner/ui/settings_screen.dart';

import 'fake_strava.dart';
import 'strava_test.dart' show connectedClient, secret, simulate;

Widget app(StravaClient strava, UploadQueue uploads, Widget home) => Services(
      strava: strava,
      uploads: uploads,
      child: MaterialApp(home: home),
    );

void phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

RunResult shortRun() => simulate(Workout(name: 'Quick 2 × 400', items: [
      RepeatBlock(count: 2, items: [
        WorkoutStep.distance(StepType.fast, 400, pace: PaceRange.around(300)),
        WorkoutStep.time(StepType.jog, 60),
      ]),
    ]));

Future<AppSettings> autoMode({bool auto = true}) async {
  SharedPreferences.setMockInitialValues({'settings.stravaAutoUpload': auto});
  return AppSettings.open();
}

void main() {
  testWidgets('settings: enter app, connect, see athlete, disconnect',
      (tester) async {
    phone(tester);
    final fake = FakeStrava();
    final strava = StravaClient(
      store: MemoryCredentialStore(),
      httpClient: fake.client,
      authenticate: (_) async =>
          'intervalrunner://localhost?code=abc&scope=read,activity:write',
    );
    final uploads = UploadQueue(store: MemoryPendingStore(), strava: strava);
    await tester.pumpWidget(app(
        strava,
        uploads,
        SettingsScreen(
            strava: strava, uploads: uploads, settings: await autoMode())));

    expect(find.text('localhost'), findsOneWidget); // callback domain hint
    await tester.enterText(find.byKey(const Key('strava-client-id')), '12345');
    await tester.enterText(
        find.byKey(const Key('strava-client-secret')), secret);
    await tester.ensureVisible(find.byKey(const Key('strava-connect')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('strava-connect')));
    await tester.pumpAndSettle();

    expect(find.text('Connected as Lukas Runner'), findsOneWidget);

    await tester.tap(find.byKey(const Key('strava-disconnect')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disconnect').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('strava-connect')), findsOneWidget);
    uploads.dispose();
  });

  testWidgets('settings: bad client id shows an error', (tester) async {
    phone(tester);
    final strava = StravaClient(store: MemoryCredentialStore());
    final uploads = UploadQueue(store: MemoryPendingStore(), strava: strava);
    await tester.pumpWidget(app(
        strava,
        uploads,
        SettingsScreen(
            strava: strava, uploads: uploads, settings: await autoMode())));
    await tester.enterText(find.byKey(const Key('strava-client-id')), 'abc');
    await tester.enterText(
        find.byKey(const Key('strava-client-secret')), secret);
    await tester.ensureVisible(find.byKey(const Key('strava-connect')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('strava-connect')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Client ID is a number'), findsOneWidget);
    uploads.dispose();
  });

  testWidgets('summary uploads the run and shows "Open in Strava"',
      (tester) async {
    phone(tester);
    final fake = FakeStrava();
    final strava = connectedClient(fake);
    await strava.load();
    final uploads = UploadQueue(
        store: MemoryPendingStore(), strava: strava, pollEvery: Duration.zero);
    // The run controller saves the run when the workout ends.
    final run = shortRun();
    final saved = uploads.add(run);
    await tester.pumpWidget(
        app(strava, uploads, RunSummaryScreen(result: run, savedRun: saved)));
    // Saving and uploading against the fake server run on the test clock.
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
        find.byKey(const Key('upload-status')), 200);
    expect(find.text('Uploaded to Strava'), findsOneWidget);
    expect(find.text('Open in Strava'), findsOneWidget);
    expect(fake.uploadBodies, hasLength(1));
    uploads.dispose();
  });

  testWidgets('simulated runs are not uploaded', (tester) async {
    phone(tester);
    final fake = FakeStrava();
    final strava = connectedClient(fake);
    await strava.load();
    final uploads = UploadQueue(store: MemoryPendingStore(), strava: strava);
    await tester.pumpWidget(app(strava, uploads,
        RunSummaryScreen(result: shortRun(), simulated: true)));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
        find.byKey(const Key('upload-status')), 200);
    expect(find.text('Simulated run: not uploaded to Strava.'), findsOneWidget);
    expect(uploads.items, isEmpty);
    expect(fake.uploadBodies, isEmpty);
    uploads.dispose();
  });

  testWidgets('settings: export is the default, automatic needs a switch',
      (tester) async {
    phone(tester);
    final strava = StravaClient(store: MemoryCredentialStore());
    final settings = await autoMode(auto: false);
    final uploads = UploadQueue(
        store: MemoryPendingStore(),
        strava: strava,
        autoUpload: () => settings.stravaAutoUpload);
    await tester.pumpWidget(app(strava, uploads,
        SettingsScreen(strava: strava, uploads: uploads, settings: settings)));
    expect(find.textContaining('strava.com/upload'), findsOneWidget);
    expect(find.byKey(const Key('strava-connect')), findsNothing);

    await tester.tap(find.text('Automatic'));
    await tester.pumpAndSettle();
    expect(settings.stravaAutoUpload, isTrue);
    expect(find.byKey(const Key('strava-connect')), findsOneWidget);
    uploads.dispose();
  });

  testWidgets('export mode: export the file, then mark as uploaded',
      (tester) async {
    phone(tester);
    final fake = FakeStrava();
    final strava = connectedClient(fake);
    await strava.load();
    final uploads = UploadQueue(
        store: MemoryPendingStore(), strava: strava, autoUpload: () => false);

    // Simulated clipboard (the real one only exists on a device).
    String? clipboard;
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    final shared = <(String, String)>[];
    RunExport.share =
        ({required bytes, required fileName, required title, origin}) async {
      shared.add((fileName, String.fromCharCodes(bytes)));
    };
    addTearDown(() => RunExport.share = _noShare);

    final run = shortRun();
    final saved = uploads.add(run);
    await tester.pumpWidget(
        app(strava, uploads, RunSummaryScreen(result: run, savedRun: saved)));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('export-file')));
    await tester.pumpAndSettle();
    expect(find.text('Put this run on Strava'), findsOneWidget);
    expect(fake.requests, isEmpty, reason: 'export mode never calls Strava');

    await tester.tap(find.byKey(const Key('export-file')));
    await tester.pumpAndSettle();
    expect(shared.single.$1, endsWith('Quick 2 × 400.tcx'));
    expect(shared.single.$2, contains('<Lap StartTime='));
    expect(clipboard, contains('Rep 1/2:'));
    expect(
        find.text('Description copied: paste it on Strava.'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('mark-uploaded')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mark-uploaded')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-uploaded')));
    await tester.pumpAndSettle();
    expect(find.text('Marked as uploaded to Strava'), findsOneWidget);
    expect(uploads.open, isEmpty);
    uploads.dispose();
  });
}

Future<void> _noShare(
        {required List<int> bytes,
        required String fileName,
        required String title,
        Rect? origin}) async =>
    throw StateError('share not set up');
