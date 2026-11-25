import 'package:flutter/material.dart';

void main() => runApp(const IntervalRunnerApp());

class IntervalRunnerApp extends StatelessWidget {
  const IntervalRunnerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Interval Runner',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepOrange),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepOrange,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const Scaffold(
        body: Center(
          child: Text(
            'Interval Runner\nSetup works — features coming next.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}
