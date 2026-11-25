import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';

import 'calendar/training_plan.dart';
import 'data/settings.dart';
import 'data/workout_repository.dart';
import 'services.dart';
import 'strava/strava_client.dart';
import 'strava/upload_queue.dart';
import 'ui/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final repo = await WorkoutRepository.open();
  final settings = await AppSettings.open();

  // On the web (used only for testing) there is no keychain / file system.
  final strava = StravaClient(
      store: kIsWeb ? MemoryCredentialStore() : SecureCredentialStore());
  await strava.load();
  final PendingStore pending = kIsWeb
      ? MemoryPendingStore()
      : FilePendingStore(Directory(
          '${(await getApplicationSupportDirectory()).path}/pending_uploads'));
  final uploads = UploadQueue(
      store: pending,
      strava: strava,
      autoUpload: () => settings.stravaAutoUpload);
  await uploads.init();
  final plan =
      TrainingPlan(source: defaultCalendarSource(), settings: settings);
  await plan.refresh();

  // The run screen is designed for portrait (SPEC 6).
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(IntervalRunnerApp(
      repo: repo,
      settings: settings,
      strava: strava,
      uploads: uploads,
      plan: plan));
}

class IntervalRunnerApp extends StatefulWidget {
  const IntervalRunnerApp({
    super.key,
    required this.repo,
    required this.settings,
    required this.strava,
    required this.uploads,
    required this.plan,
  });

  final WorkoutRepository repo;
  final AppSettings settings;
  final StravaClient strava;
  final UploadQueue uploads;
  final TrainingPlan plan;

  @override
  State<IntervalRunnerApp> createState() => _IntervalRunnerAppState();
}

class _IntervalRunnerAppState extends State<IntervalRunnerApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back in the foreground (maybe with internet again): retry uploads.
    // Also re-read the calendar: the plan may have changed, or it's a new day.
    if (state == AppLifecycleState.resumed) {
      widget.uploads.processAll();
      widget.plan.refresh();
    }
  }

  ThemeData _theme(Brightness b) => ThemeData(
        colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFFF6B1A), brightness: b),
        useMaterial3: true,
      );

  @override
  Widget build(BuildContext context) {
    return Services(
      strava: widget.strava,
      uploads: widget.uploads,
      plan: widget.plan,
      child: MaterialApp(
        title: 'Interval Runner',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        themeMode: ThemeMode.system, // follows the iPhone setting (SPEC 6)
        home: HomeScreen(repo: widget.repo, settings: widget.settings),
      ),
    );
  }
}
