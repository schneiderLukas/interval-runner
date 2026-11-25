import 'package:flutter/material.dart';

import 'data/workout_repository.dart';
import 'ui/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final repo = await WorkoutRepository.open();
  runApp(IntervalRunnerApp(repo: repo));
}

class IntervalRunnerApp extends StatelessWidget {
  const IntervalRunnerApp({super.key, required this.repo});

  final WorkoutRepository repo;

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
      home: HomeScreen(repo: repo),
    );
  }
}
