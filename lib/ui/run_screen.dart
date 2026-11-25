import 'package:flutter/material.dart';

import '../models/workout.dart';
import '../run/run_controller.dart';
import '../run/run_engine.dart';
import '../run/sources.dart';
import '../util/format.dart';
import 'run_summary_screen.dart';
import 'step_style.dart';

/// The screen shown while running. Big numbers, readable at a glance.
class RunScreen extends StatefulWidget {
  const RunScreen({super.key, required this.controller});
  final RunController controller;

  @override
  State<RunScreen> createState() => _RunScreenState();
}

class _RunScreenState extends State<RunScreen> {
  RunController get c => widget.controller;
  bool _showedSummary = false;

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
    c.start();
  }

  @override
  void dispose() {
    c.removeListener(_onChange);
    c.dispose();
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    if (c.engine.state == RunState.finished && !_showedSummary) {
      _showedSummary = true;
      // Close an open "End workout?" dialog first, so the summary replaces
      // the run screen and not the dialog.
      final runRoute = ModalRoute.of(context);
      final nav = Navigator.of(context);
      nav.popUntil((r) => r == runRoute);
      nav.pushReplacement(MaterialPageRoute(
        builder: (_) => RunSummaryScreen(
            result: c.engine.result,
            simulated: c.options.simulate,
            savedRun: c.savedRun),
      ));
      return;
    }
    setState(() {});
  }

  Future<void> _confirmEnd() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('End workout?'),
        content: const Text('The run so far is kept.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep running')),
          FilledButton(
              key: const Key('confirm-end'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('End')),
        ],
      ),
    );
    if (ok == true) c.finish();
  }

  @override
  Widget build(BuildContext context) {
    if (c.error != null) return _ErrorView(message: c.error!);
    final e = c.engine;
    if (e.state == RunState.ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final now = c.now();
    final step = e.current;
    final s = step.step;
    final color = stepColor(s.type);
    final theme = Theme.of(context);
    final paused = e.state == RunState.paused;

    // Main number: what is left of this step.
    final String bigValue;
    final String bigLabel;
    final remaining = e.remaining;
    if (s.endKind == EndKind.time) {
      bigValue = formatDuration((remaining as num).ceil());
      bigLabel = 'left';
    } else if (remaining != null) {
      bigValue = formatDistance(remaining);
      bigLabel = 'to go';
    } else {
      bigValue = formatDuration(e.stepActiveAt(now).inSeconds);
      bigLabel = 'tap Next when done';
    }

    final pace = e.useGps ? e.pace(now) : null;
    final target = s.pace;
    Color paceColor = theme.colorScheme.onSurface;
    if (pace != null && target != null) {
      paceColor = pace < target.fastest - RunEngine.paceGrace ||
              pace > target.slowest + RunEngine.paceGrace
          ? const Color(0xFFFF453A)
          : const Color(0xFF30D158);
    }
    final next = e.next;

    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (!didPop) _confirmEnd();
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Step header
              Container(
                key: const Key('step-header'),
                color: color,
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Text(step.repeatLabel,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 16)),
                      const Spacer(),
                      if (c.options.simulate)
                        const Padding(
                          padding: EdgeInsets.only(right: 8),
                          child: Chip(
                              label: Text('SIMULATION'),
                              visualDensity: VisualDensity.compact),
                        ),
                      Text('Step ${e.index + 1}/${e.steps.length}',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 16)),
                    ]),
                    const SizedBox(height: 4),
                    Text(
                      s.displayName.toUpperCase(),
                      key: const Key('step-name'),
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 34,
                          fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
              LinearProgressIndicator(
                  value: (e.index + _stepFraction(e)) / e.steps.length,
                  minHeight: 4,
                  color: color),
              if (paused)
                Container(
                  key: const Key('paused-banner'),
                  color: theme.colorScheme.tertiaryContainer,
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    e.autoPaused ? 'AUTO-PAUSED' : 'PAUSED',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.onTertiaryContainer),
                  ),
                ),
              // Big remaining value
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FittedBox(
                      child: Text(
                        bigValue,
                        key: const Key('big-value'),
                        style: const TextStyle(
                            fontSize: 110,
                            fontWeight: FontWeight.w800,
                            fontFeatures: [FontFeature.tabularFigures()]),
                      ),
                    ),
                    Text(bigLabel, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 24),
                    if (e.useGps)
                      Text(
                        pace == null ? '–:–– /km' : '${formatPace(pace)} /km',
                        key: const Key('pace'),
                        style: TextStyle(
                            fontSize: 40,
                            fontWeight: FontWeight.w700,
                            color: paceColor,
                            fontFeatures: const [FontFeature.tabularFigures()]),
                      ),
                    if (target != null && e.useGps)
                      Text('Target ${formatPaceRange(target)}',
                          style: theme.textTheme.titleMedium),
                  ],
                ),
              ),
              // Totals
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(children: [
                  _Stat('Time', formatDuration(e.totalActiveAt(now).inSeconds)),
                  if (e.useGps)
                    _Stat('Distance', formatDistance(e.totalMeters)),
                  if (c.heartRateMode case final m? when m != HeartRateMode.off)
                    _Stat('♥ bpm', '${e.heartRateAt(now) ?? '––'}',
                        key: const Key('heart-rate')),
                ]),
              ),
              const SizedBox(height: 12),
              if (next != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text('Next: ${describeStep(next.step)}',
                      key: const Key('next-step'),
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                )
              else
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: Text('Last step'),
                ),
              const SizedBox(height: 16),
              // Controls
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Row(children: [
                  _RoundButton(
                    key: const Key('end'),
                    icon: Icons.stop,
                    label: 'End',
                    onPressed: _confirmEnd,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('pause'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(72),
                        backgroundColor:
                            paused ? const Color(0xFF30D158) : null,
                        textStyle: const TextStyle(
                            fontSize: 22, fontWeight: FontWeight.bold),
                      ),
                      icon: Icon(paused ? Icons.play_arrow : Icons.pause,
                          size: 32),
                      label: Text(paused ? 'Resume' : 'Pause'),
                      onPressed: paused ? c.resume : c.pause,
                    ),
                  ),
                  const SizedBox(width: 12),
                  _RoundButton(
                    key: const Key('next'),
                    icon: Icons.skip_next,
                    label: 'Next',
                    // Emphasised when the step waits for a tap.
                    filled: !e.currentEndsAutomatically,
                    onPressed: c.skip,
                  ),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  double _stepFraction(RunEngine e) {
    final s = e.current.step;
    if (s.value <= 0) return 0;
    return switch (s.endKind) {
      EndKind.time =>
        (e.stepActive.inMilliseconds / 1000 / s.value).clamp(0, 1),
      EndKind.distance =>
        e.useGps ? (e.stepMeters / s.value).clamp(0.0, 1.0) : 0,
      EndKind.manual => 0,
    };
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, {super.key});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: Theme.of(context).textTheme.labelLarge),
          // Shrinks instead of wrapping when three values share a row.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value,
                maxLines: 1,
                style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()])),
          ),
        ]),
      );
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.filled = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final style = (filled ? FilledButton.styleFrom : OutlinedButton.styleFrom)(
      minimumSize: const Size(72, 72),
      padding: EdgeInsets.zero,
    );
    final child = Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 28),
      Text(label),
    ]);
    return filled
        ? FilledButton(style: style, onPressed: onPressed, child: child)
        : OutlinedButton(style: style, onPressed: onPressed, child: child);
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Cannot start')),
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            const Icon(Icons.location_off, size: 64),
            const SizedBox(height: 16),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 24),
            FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Back')),
          ]),
        ),
      );
}
