import 'package:flutter/material.dart';

import '../models/workout.dart';
import '../util/format.dart';
import 'step_style.dart';

/// Opens a bottom sheet to create or edit a step. Returns null if cancelled.
Future<WorkoutStep?> showStepSheet(BuildContext context,
    {WorkoutStep? initial}) {
  return showModalBottomSheet<WorkoutStep>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _StepSheet(initial: initial),
  );
}

class _StepSheet extends StatefulWidget {
  const _StepSheet({this.initial});
  final WorkoutStep? initial;

  @override
  State<_StepSheet> createState() => _StepSheetState();
}

class _StepSheetState extends State<_StepSheet> {
  late StepType _type;
  late EndKind _endKind;
  late final TextEditingController _meters;
  late final TextEditingController _time;
  late bool _paceOn;
  late final TextEditingController _paceFrom;
  late final TextEditingController _paceTo;
  late final TextEditingController _name;
  String? _error;

  @override
  void initState() {
    super.initState();
    final s = widget.initial;
    _type = s?.type ?? StepType.fast;
    _endKind = s?.endKind ?? EndKind.distance;
    _meters = TextEditingController(
        text: s?.endKind == EndKind.distance ? '${s!.value}' : '400');
    _time = TextEditingController(
        text: s?.endKind == EndKind.time ? formatDuration(s!.value) : '2:00');
    _paceOn = s?.pace != null;
    _paceFrom = TextEditingController(
        text: s?.pace != null ? formatPace(s!.pace!.fastest) : '');
    _paceTo = TextEditingController(
        text: s?.pace != null ? formatPace(s!.pace!.slowest) : '');
    _name = TextEditingController(text: s?.name ?? '');
  }

  @override
  void dispose() {
    for (final c in [_meters, _time, _paceFrom, _paceTo, _name]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    int value = 0;
    switch (_endKind) {
      case EndKind.distance:
        final m = int.tryParse(_meters.text.trim());
        if (m == null || m <= 0 || m > 100000) {
          return setState(
              () => _error = 'Enter a distance in meters, e.g. 400');
        }
        value = m;
      case EndKind.time:
        final t = parseMinSec(_time.text);
        if (t == null || t <= 0) {
          return setState(() => _error = 'Enter a time as m:ss, e.g. 2:00');
        }
        value = t;
      case EndKind.manual:
        value = 0;
    }

    PaceRange? pace;
    if (_paceOn && _endKind != EndKind.manual) {
      final a = parseMinSec(_paceFrom.text);
      final b =
          parseMinSec(_paceTo.text.isEmpty ? _paceFrom.text : _paceTo.text);
      if (a == null || b == null || a <= 0 || b <= 0) {
        return setState(
            () => _error = 'Enter the pace as m:ss per km, e.g. 4:55');
      }
      pace = PaceRange(a < b ? a : b, a < b ? b : a);
    }

    final name = _name.text.trim();
    Navigator.pop(
      context,
      WorkoutStep(
        id: widget.initial?.id,
        type: _type,
        endKind: _endKind,
        value: value,
        pace: pace,
        name: name.isEmpty ? null : name,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.initial == null ? 'Add step' : 'Edit step',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            _label('Type'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in StepType.values)
                  ChoiceChip(
                    key: Key('type-${t.name}'),
                    avatar: Icon(stepIcon(t), size: 18, color: stepColor(t)),
                    label: Text(t.label),
                    selected: _type == t,
                    onSelected: (_) => setState(() => _type = t),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            _label('Ends after'),
            SegmentedButton<EndKind>(
              segments: const [
                ButtonSegment(value: EndKind.distance, label: Text('Distance')),
                ButtonSegment(value: EndKind.time, label: Text('Time')),
                ButtonSegment(value: EndKind.manual, label: Text('Manual')),
              ],
              selected: {_endKind},
              onSelectionChanged: (v) => setState(() => _endKind = v.first),
            ),
            const SizedBox(height: 12),
            if (_endKind == EndKind.distance) ...[
              TextField(
                key: const Key('meters'),
                controller: _meters,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    labelText: 'Distance', suffixText: 'm'),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                for (final m in [80, 200, 400, 800, 1000, 1500, 3000])
                  ActionChip(
                    label: Text(formatDistance(m)),
                    onPressed: () => setState(() => _meters.text = '$m'),
                  ),
              ]),
            ],
            if (_endKind == EndKind.time) ...[
              TextField(
                key: const Key('time'),
                controller: _time,
                keyboardType: TextInputType.datetime,
                decoration: const InputDecoration(
                    labelText: 'Time', hintText: 'm:ss', suffixText: 'min'),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                for (final s in [30, 60, 90, 120, 180, 240, 600, 900])
                  ActionChip(
                    label: Text(formatDuration(s)),
                    onPressed: () =>
                        setState(() => _time.text = formatDuration(s)),
                  ),
              ]),
            ],
            if (_endKind == EndKind.manual)
              const Text('The step lasts until you tap "Next" during the run.'),
            if (_endKind != EndKind.manual) ...[
              const SizedBox(height: 12),
              SwitchListTile(
                key: const Key('pace-switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Target pace'),
                subtitle:
                    const Text('Warns you if you are too fast or too slow'),
                value: _paceOn,
                onChanged: (v) => setState(() => _paceOn = v),
              ),
              if (_paceOn)
                Row(children: [
                  Expanded(
                    child: TextField(
                      key: const Key('pace-from'),
                      controller: _paceFrom,
                      keyboardType: TextInputType.datetime,
                      decoration: const InputDecoration(
                          labelText: 'From', hintText: '4:55'),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: Text('–'),
                  ),
                  Expanded(
                    child: TextField(
                      key: const Key('pace-to'),
                      controller: _paceTo,
                      keyboardType: TextInputType.datetime,
                      decoration: const InputDecoration(
                          labelText: 'To', hintText: '5:05', suffixText: '/km'),
                    ),
                  ),
                ]),
            ],
            const SizedBox(height: 12),
            TextField(
              key: const Key('name'),
              controller: _name,
              decoration: InputDecoration(
                  labelText: 'Name (optional)', hintText: _type.label),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('save-step'),
              onPressed: _save,
              child: const Text('Save step'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text, style: Theme.of(context).textTheme.labelLarge),
      );
}
