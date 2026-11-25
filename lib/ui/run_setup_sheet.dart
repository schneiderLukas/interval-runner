import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/settings.dart';
import '../models/workout.dart';
import '../run/run_controller.dart';
import '../run/sources.dart';
import '../services.dart';
import '../util/format.dart';
import 'run_screen.dart';

/// Shows the pre-run options, then opens the run screen.
Future<void> startRun(
    BuildContext context, Workout workout, AppSettings settings) async {
  if (workout.flatten().isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one step first.')));
    return;
  }
  final options = await showModalBottomSheet<RunOptions>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _RunSetupSheet(workout: workout, settings: settings),
  );
  if (options == null || !context.mounted) return;
  final uploads = Services.maybeOf(context)?.uploads;
  await Navigator.of(context).push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => RunScreen(
      controller:
          RunController(workout: workout, options: options, uploads: uploads),
    ),
  ));
}

bool get _onIPhone => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

class _RunSetupSheet extends StatefulWidget {
  const _RunSetupSheet({required this.workout, required this.settings});
  final Workout workout;
  final AppSettings settings;

  @override
  State<_RunSetupSheet> createState() => _RunSetupSheetState();
}

class _RunSetupSheetState extends State<_RunSetupSheet> {
  late bool _treadmill = widget.settings.treadmill;
  late bool _autoPause = widget.settings.autoPause;
  late double _beepVolume = widget.settings.beepVolume;
  late bool _heartRate = widget.settings.heartRate;
  bool _starting = false;
  bool _simulate = false;
  double _speed = 10;

  @override
  Widget build(BuildContext context) {
    final w = widget.workout;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(w.name, style: Theme.of(context).textTheme.titleLarge),
            Text('${describeEstimate(w.estimate())} · '
                '${formatStepCount(w.flatten().length)}'),
            const SizedBox(height: 12),
            SwitchListTile(
              key: const Key('opt-treadmill'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Treadmill mode'),
              subtitle: Text(w.needsGps
                  ? 'No GPS. Distance steps end when you tap Next.'
                  : 'No GPS, time-based steps only.'),
              value: _treadmill,
              onChanged: (v) => setState(() => _treadmill = v),
            ),
            SwitchListTile(
              key: const Key('opt-autopause'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Auto-pause'),
              subtitle: const Text(
                  'Pauses when you stand still (not during rest steps).'),
              value: _autoPause && !_treadmill,
              onChanged:
                  _treadmill ? null : (v) => setState(() => _autoPause = v),
            ),
            SwitchListTile(
              key: const Key('opt-heart-rate'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Heart rate'),
              subtitle: const Text(
                  'From AirPods Pro 3 or Apple Watch, via Apple Health.'),
              value: _heartRate,
              onChanged: (v) => setState(() => _heartRate = v),
            ),
            const SizedBox(height: 8),
            Text('Beep volume', style: Theme.of(context).textTheme.bodyLarge),
            const SizedBox(height: 6),
            SegmentedButton<double>(
              key: const Key('opt-beep-volume'),
              segments: const [
                ButtonSegment(value: BeepVolume.low, label: Text('Low')),
                ButtonSegment(value: BeepVolume.medium, label: Text('Medium')),
                ButtonSegment(value: BeepVolume.high, label: Text('High')),
              ],
              selected: {_beepVolume},
              onSelectionChanged: (v) => setState(() => _beepVolume = v.first),
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Testing'),
              initiallyExpanded: _simulate,
              children: [
                SwitchListTile(
                  key: const Key('opt-simulate'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Simulated run'),
                  subtitle: const Text(
                      'A virtual runner at the target paces, no GPS needed.'),
                  value: _simulate,
                  onChanged: (v) => setState(() => _simulate = v),
                ),
                if (_simulate)
                  SegmentedButton<double>(
                    segments: const [
                      ButtonSegment(value: 1, label: Text('1×')),
                      ButtonSegment(value: 10, label: Text('10×')),
                      ButtonSegment(value: 30, label: Text('30×')),
                    ],
                    selected: {_speed},
                    onSelectionChanged: (v) => setState(() => _speed = v.first),
                  ),
                const SizedBox(height: 8),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('start-run'),
              icon: const Icon(Icons.play_arrow),
              label: const Text('Start run'),
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56)),
              onPressed: _starting
                  ? null
                  : () async {
                      setState(() => _starting = true);
                      widget.settings.treadmill = _treadmill;
                      widget.settings.autoPause = _autoPause;
                      widget.settings.beepVolume = _beepVolume;
                      widget.settings.heartRate = _heartRate;
                      // Apple asks for the Health permission once, before the
                      // first run; afterwards this returns right away.
                      if (_heartRate && !_simulate && _onIPhone) {
                        final error =
                            await HealthKitHeartRate.requestAuthorization();
                        if (error != null && context.mounted) {
                          // E.g. the install lost the Health permission: say so
                          // once, the run works without heart rate.
                          ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('No heart rate: $error')));
                        }
                      }
                      if (!context.mounted) return;
                      Navigator.pop(
                        context,
                        RunOptions(
                          treadmill: _treadmill,
                          autoPause: _autoPause && !_treadmill,
                          simulate: _simulate,
                          simulationSpeed: _speed,
                          beepVolume: _beepVolume,
                          heartRate: _heartRate,
                        ),
                      );
                    },
            ),
          ],
        ),
      ),
    );
  }
}
