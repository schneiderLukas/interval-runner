import 'package:flutter/material.dart';

import '../data/settings.dart';
import '../data/workout_repository.dart';
import '../models/templates.dart';
import '../models/workout.dart';
import '../util/format.dart';
import 'editor_screen.dart';
import 'run_setup_sheet.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.repo, required this.settings});

  final WorkoutRepository repo;
  final AppSettings settings;

  void _open(BuildContext context, Workout w) {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => EditorScreen(repo: repo, settings: settings, workout: w)));
  }

  Future<void> _newWorkout(BuildContext context) async {
    final created = await showModalBottomSheet<Workout>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => ListView(
          controller: scroll,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('New workout',
                  style: Theme.of(ctx).textTheme.titleLarge),
            ),
            ListTile(
              key: const Key('new-empty'),
              leading: const Icon(Icons.add),
              title: const Text('Empty workout'),
              onTap: () => Navigator.pop(ctx, Workout(name: 'New workout')),
            ),
            const Divider(),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Text('From your training plan'),
            ),
            for (final t in builtInTemplates)
              ListTile(
                key: Key('template-${t.title}'),
                leading: const Icon(Icons.directions_run),
                title: Text(t.title),
                subtitle: Text(
                    '${t.subtitle}\n${describeEstimate(t.build().estimate())}'),
                isThreeLine: true,
                onTap: () => Navigator.pop(ctx, t.build()),
              ),
          ],
        ),
      ),
    );
    if (created == null || !context.mounted) return;
    await repo.upsert(created);
    if (context.mounted) _open(context, created);
  }

  Future<void> _confirmDelete(BuildContext context, Workout w) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "${w.name}"?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) await repo.delete(w.id);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Interval Runner')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('new-workout'),
        onPressed: () => _newWorkout(context),
        icon: const Icon(Icons.add),
        label: const Text('New workout'),
      ),
      body: ListenableBuilder(
        listenable: repo,
        builder: (context, _) {
          final list = repo.workouts;
          if (list.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.directions_run, size: 64),
                  const SizedBox(height: 16),
                  Text('No workouts yet',
                      style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  const Text(
                    'Start from one of your training-plan templates '
                    'or build your own intervals.',
                    textAlign: TextAlign.center,
                  ),
                ]),
              ),
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
            itemCount: list.length,
            itemBuilder: (context, i) {
              final w = list[i];
              final steps = w.flatten().length;
              return Card(
                key: Key('workout-${w.id}'),
                child: ListTile(
                  leading: IconButton.filledTonal(
                    key: Key('start-${w.id}'),
                    tooltip: 'Start',
                    icon: const Icon(Icons.play_arrow),
                    onPressed: () => startRun(context, w, settings),
                  ),
                  title: Text(w.name),
                  subtitle: Text(steps == 0
                      ? 'No steps yet'
                      : '${describeEstimate(w.estimate())} · ${formatStepCount(steps)}'),
                  onTap: () => _open(context, w),
                  trailing: PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'duplicate') repo.duplicate(w);
                      if (v == 'delete') _confirmDelete(context, w);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
