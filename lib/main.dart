import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/settings.dart';
import 'data/workout_repository.dart';
import 'ui/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final repo = await WorkoutRepository.open();
  final settings = await AppSettings.open();
  // The run screen is designed for portrait (SPEC 6).
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(IntervalRunnerApp(repo: repo, settings: settings));
}

class IntervalRunnerApp extends StatelessWidget {
  const IntervalRunnerApp(
      {super.key, required this.repo, required this.settings});

  final WorkoutRepository repo;
  final AppSettings settings;

  ThemeData _theme(Brightness b) => ThemeData(
        colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFFF6B1A), brightness: b),
        useMaterial3: true,
      );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Interval Runner',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: ThemeMode.system, // follows the iPhone setting (SPEC 6)
      home: HomeScreen(repo: repo, settings: settings),
    );
  }
}
