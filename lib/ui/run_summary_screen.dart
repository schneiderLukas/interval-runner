import 'package:flutter/material.dart';

import '../run/run_engine.dart';
import '../util/format.dart';
import 'step_style.dart';

/// Shown right after a run: totals and one row per step (lap).
class RunSummaryScreen extends StatelessWidget {
  const RunSummaryScreen({super.key, required this.result});
  final RunResult result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Run complete'),
        automaticallyImplyLeading: false,
        actions: [
          TextButton(
            key: const Key('summary-done'),
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(r.workoutName, style: theme.textTheme.headlineSmall),
          const SizedBox(height: 12),
          Row(children: [
            if (r.usedGps) _Total('Distance', formatDistance(r.meters)),
            _Total('Time', formatDuration(r.active.inSeconds)),
            if (r.avgPace != null)
              _Total('Avg pace', '${formatPace(r.avgPace!)} /km'),
          ]),
          const SizedBox(height: 20),
          Text('Steps', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          for (var i = 0; i < r.laps.length; i++) _LapRow(i + 1, r.laps[i]),
          const SizedBox(height: 20),
          Text(
            'Strava upload comes in the next version.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _Total extends StatelessWidget {
  const _Total(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: Theme.of(context).textTheme.labelLarge),
          Text(value,
              style:
                  const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
        ]),
      );
}

class _LapRow extends StatelessWidget {
  const _LapRow(this.number, this.lap);
  final int number;
  final Lap lap;

  @override
  Widget build(BuildContext context) {
    final s = lap.step.step;
    final hit = lap.hitTarget;
    final pace = lap.avgPace;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 3),
      child: ListTile(
        dense: true,
        leading: CircleAvatar(
          radius: 14,
          backgroundColor: stepColor(s.type),
          child: Text('$number',
              style: const TextStyle(color: Colors.white, fontSize: 12)),
        ),
        title: Text([
          s.displayName,
          if (lap.step.repeatLabel.isNotEmpty) lap.step.repeatLabel,
          if (lap.skipped) 'ended early',
        ].join(' · ')),
        subtitle: Text([
          if (lap.meters > 0) formatDistance(lap.meters),
          formatDuration(lap.active.inSeconds),
          if (pace != null) '${formatPace(pace)} /km',
        ].join(' · ')),
        trailing: hit == null
            ? null
            : Icon(hit ? Icons.check_circle : Icons.cancel,
                color: hit ? const Color(0xFF30D158) : const Color(0xFFFF453A)),
      ),
    );
  }
}
