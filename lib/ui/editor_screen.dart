import 'package:flutter/material.dart';

import '../data/settings.dart';
import '../data/workout_repository.dart';
import '../models/workout.dart';
import '../util/format.dart';
import 'run_setup_sheet.dart';
import 'step_sheet.dart';
import 'step_style.dart';

/// Edits one workout. Every change is saved immediately.
class EditorScreen extends StatefulWidget {
  const EditorScreen(
      {super.key,
      required this.repo,
      required this.settings,
      required this.workout});

  final WorkoutRepository repo;
  final AppSettings settings;
  final Workout workout;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

enum _ItemAction { edit, duplicate, moveUp, moveDown, delete }

class _EditorScreenState extends State<EditorScreen> {
  late final TextEditingController _name =
      TextEditingController(text: widget.workout.name);

  Workout get w => widget.workout;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _changed() {
    setState(() {});
    widget.repo.upsert(w);
  }

  Future<void> _addStep(List<WorkoutItem> list) async {
    final step = await showStepSheet(context);
    if (step == null) return;
    list.add(step);
    _changed();
  }

  void _addRepeat(List<WorkoutItem> list) {
    list.add(RepeatBlock(count: 4, items: [
      WorkoutStep.distance(StepType.fast, 400),
      WorkoutStep.time(StepType.jog, 120),
    ]));
    _changed();
  }

  Future<void> _onAction(
      _ItemAction action, List<WorkoutItem> list, int index) async {
    final item = list[index];
    switch (action) {
      case _ItemAction.edit:
        if (item is WorkoutStep) {
          final edited = await showStepSheet(context, initial: item);
          if (edited == null) return;
          list[index] = edited;
        }
      case _ItemAction.duplicate:
        list.insert(index + 1, item.copyFresh());
      case _ItemAction.moveUp:
        if (index == 0) return;
        list.insert(index - 1, list.removeAt(index));
      case _ItemAction.moveDown:
        if (index == list.length - 1) return;
        list.insert(index + 1, list.removeAt(index));
      case _ItemAction.delete:
        list.removeAt(index);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
            content:
                Text(item is RepeatBlock ? 'Repeat deleted' : 'Step deleted'),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () {
                list.insert(index.clamp(0, list.length), item);
                _changed();
              },
            ),
          ));
    }
    _changed();
  }

  Widget _menu(List<WorkoutItem> list, int index) {
    final isStep = list[index] is WorkoutStep;
    return PopupMenuButton<_ItemAction>(
      key: Key('menu-${list[index].id}'),
      onSelected: (a) => _onAction(a, list, index),
      itemBuilder: (_) => [
        if (isStep)
          const PopupMenuItem(value: _ItemAction.edit, child: Text('Edit')),
        const PopupMenuItem(
            value: _ItemAction.duplicate, child: Text('Duplicate')),
        if (index > 0)
          const PopupMenuItem(
              value: _ItemAction.moveUp, child: Text('Move up')),
        if (index < list.length - 1)
          const PopupMenuItem(
              value: _ItemAction.moveDown, child: Text('Move down')),
        const PopupMenuItem(value: _ItemAction.delete, child: Text('Delete')),
      ],
    );
  }

  List<Widget> _buildList(List<WorkoutItem> list, {int depth = 0}) => [
        for (var i = 0; i < list.length; i++)
          switch (list[i]) {
            final WorkoutStep s => _stepTile(s, list, i),
            final RepeatBlock r => _repeatCard(r, list, i, depth),
          },
      ];

  Widget _stepTile(WorkoutStep s, List<WorkoutItem> list, int index) {
    final color = stepColor(s.type);
    return Card(
      key: Key('step-${s.id}'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(children: [
          Container(width: 6, color: color),
          Expanded(
            child: ListTile(
              leading: Icon(stepIcon(s.type), color: color),
              title: Text('${s.displayName} · ${formatEnd(s)}'),
              subtitle: s.pace == null ? null : Text(formatPaceRange(s.pace!)),
              onTap: () => _onAction(_ItemAction.edit, list, index),
              trailing: _menu(list, index),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _repeatCard(
      RepeatBlock r, List<WorkoutItem> list, int index, int depth) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: Key('repeat-${r.id}'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      color: depth.isEven
          ? scheme.surfaceContainerHigh
          : scheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const Icon(Icons.repeat, size: 20),
              const SizedBox(width: 8),
              Text('Repeat', style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              IconButton(
                key: Key('minus-${r.id}'),
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: r.count > 1
                    ? () {
                        r.count--;
                        _changed();
                      }
                    : null,
              ),
              Text('${r.count}×',
                  key: Key('count-${r.id}'),
                  style: Theme.of(context).textTheme.titleMedium),
              IconButton(
                key: Key('plus-${r.id}'),
                icon: const Icon(Icons.add_circle_outline),
                onPressed: r.count < 99
                    ? () {
                        r.count++;
                        _changed();
                      }
                    : null,
              ),
              _menu(list, index),
            ]),
            if (r.items.isEmpty)
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text('Empty — add a step'),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Column(children: _buildList(r.items, depth: depth + 1)),
            ),
            Wrap(spacing: 4, children: [
              TextButton.icon(
                onPressed: () => _addStep(r.items),
                icon: const Icon(Icons.add),
                label: const Text('Step'),
              ),
              if (depth < 2)
                TextButton.icon(
                  onPressed: () => _addRepeat(r.items),
                  icon: const Icon(Icons.repeat),
                  label: const Text('Repeat'),
                ),
            ]),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final est = w.estimate();
    final stepCount = w.flatten().length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit workout'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton.icon(
              key: const Key('editor-start'),
              onPressed: () => startRun(context, w, widget.settings),
              icon: const Icon(Icons.play_arrow),
              label: const Text('Start'),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
        children: [
          TextField(
            key: const Key('workout-name'),
            controller: _name,
            style: Theme.of(context).textTheme.titleLarge,
            decoration: const InputDecoration(labelText: 'Name'),
            onChanged: (v) {
              w.name = v.trim().isEmpty ? 'Workout' : v.trim();
              widget.repo.upsert(w);
            },
          ),
          const SizedBox(height: 8),
          Text(
            stepCount == 0
                ? 'No steps yet'
                : '${describeEstimate(est)} · ${formatStepCount(stepCount)}',
            key: const Key('estimate'),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          if (!w.needsGps && stepCount > 0)
            const Text('Works in treadmill mode (no distance steps).'),
          const SizedBox(height: 8),
          ..._buildList(w.items),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Expanded(
              child: FilledButton.icon(
                key: const Key('add-step'),
                onPressed: () => _addStep(w.items),
                icon: const Icon(Icons.add),
                label: const Text('Add step'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('add-repeat'),
                onPressed: () => _addRepeat(w.items),
                icon: const Icon(Icons.repeat),
                label: const Text('Add repeat'),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
