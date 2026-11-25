import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/settings.dart';
import '../data/workout_repository.dart';
import '../models/templates.dart';
import '../models/workout.dart';
import '../util/format.dart';
import '../services.dart';
import '../sharing/workout_share.dart';
import '../strava/export.dart';
import '../strava/upload_queue.dart';
import 'editor_screen.dart';
import 'run_setup_sheet.dart';
import 'run_summary_screen.dart' show confirmDiscard;
import 'settings_screen.dart';
import 'today_card.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.repo, required this.settings});

  final WorkoutRepository repo;
  final AppSettings settings;

  void _open(BuildContext context, Workout w) {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) =>
            EditorScreen(repo: repo, settings: settings, workout: w)));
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
            ListTile(
              key: const Key('new-paste'),
              leading: const Icon(Icons.content_paste),
              title: const Text('Paste workout'),
              subtitle: const Text('Copy a workout a friend sent you, then '
                  'tap here.'),
              onTap: () async {
                final text = (await Clipboard.getData('text/plain'))?.text;
                final w = text == null ? null : workoutFromText(text);
                if (!ctx.mounted) return;
                if (w == null) {
                  ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                      content: Text('No workout found. Copy the whole '
                          'message (with the "Workout:" line) first.')));
                  return;
                }
                Navigator.pop(ctx, w);
              },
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

  /// Sends the workout as a text message (copied to the clipboard as well).
  Future<void> _share(BuildContext context, Workout w) async {
    final text = shareText(w);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      // sharing below still works
    }
    var shown = false;
    try {
      shown = await shareTextSheet(text, w.name);
    } catch (_) {
      // no share sheet (e.g. browser): the clipboard has it
    }
    if (!shown) {
      messenger.showSnackBar(const SnackBar(
          content: Text('Workout copied. Paste it into a message.')));
    }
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
      appBar: AppBar(
        title: const Text('Interval Runner'),
        actions: [
          if (Services.maybeOf(context) case final s?)
            IconButton(
              key: const Key('open-settings'),
              tooltip: 'Settings',
              icon: const Icon(Icons.settings),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => SettingsScreen(
                      strava: s.strava,
                      uploads: s.uploads,
                      settings: settings,
                      plan: s.plan))),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('new-workout'),
        onPressed: () => _newWorkout(context),
        icon: const Icon(Icons.add),
        label: const Text('New workout'),
      ),
      // One scrolling list: the cards on top must not squeeze the workouts
      // off a small screen.
      body: _buildList(context, header: [
        _UploadBanner(settings: settings),
        if (Services.maybeOf(context)
            case Services(plan: final plan?) && final s)
          TodayCard(
            plan: plan,
            repo: repo,
            settings: settings,
            openSettings: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => SettingsScreen(
                    strava: s.strava,
                    uploads: s.uploads,
                    settings: settings,
                    plan: s.plan))),
          ),
      ]),
    );
  }

  Widget _buildList(BuildContext context, {required List<Widget> header}) {
    return ListenableBuilder(
      listenable: repo,
      builder: (context, _) {
        final list = repo.workouts;
        if (list.isEmpty) {
          return ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                ...header,
                Padding(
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
              ]);
        }
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 96),
          itemCount: header.length + list.length,
          itemBuilder: (context, index) {
            if (index < header.length) return header[index];
            final i = index - header.length;
            final w = list[i];
            final steps = w.flatten().length;
            return Card(
              key: Key('workout-${w.id}'),
              margin: EdgeInsets.fromLTRB(12, i == 0 ? 8 : 4, 12, 4),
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
                    if (v == 'share') _share(context, w);
                    if (v == 'delete') _confirmDelete(context, w);
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'share', child: Text('Share')),
                    PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
                    PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// "1 run waiting for Strava upload" with a button to act on it.
class _UploadBanner extends StatelessWidget {
  const _UploadBanner({required this.settings});
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final services = Services.maybeOf(context);
    if (services == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: services.uploads,
      builder: (context, _) {
        final open = services.uploads.open;
        if (open.isEmpty) return const SizedBox.shrink();
        final busy = open.any((u) =>
            u.state == UploadState.uploading ||
            u.state == UploadState.processing);
        final needsLogin = open.any((u) => u.state == UploadState.notConnected);
        final toExport = open.every((u) => u.state == UploadState.exportReady);
        final n = open.length;
        final runs = '$n run${n == 1 ? '' : 's'}';
        final text = busy
            ? 'Uploading to Strava…'
            : toExport
                ? '$runs to put on Strava'
                : '$runs waiting for Strava upload'
                    '${needsLogin ? ' (not connected)' : ''}';
        return MaterialBanner(
          key: const Key('upload-banner'),
          leading: Icon(busy ? Icons.cloud_upload : Icons.cloud_queue),
          content: Text(text),
          actions: [
            if (toExport)
              const SizedBox.shrink()
            else if (needsLogin)
              TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => SettingsScreen(
                        strava: services.strava,
                        uploads: services.uploads,
                        settings: settings))),
                child: const Text('Connect'),
              )
            else
              TextButton(
                onPressed: busy ? null : services.uploads.retryAll,
                child: const Text('Retry'),
              ),
            TextButton(
              key: const Key('upload-details'),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                showDragHandle: true,
                builder: (_) => _PendingList(uploads: services.uploads),
              ),
              child: const Text('Details'),
            ),
          ],
        );
      },
    );
  }
}

/// The runs not on Strava yet, with their status and a way to delete one.
class _PendingList extends StatelessWidget {
  const _PendingList({required this.uploads});
  final UploadQueue uploads;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: uploads,
        builder: (context, _) {
          final open = uploads.open;
          if (open.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Text('All runs are on Strava.'),
            );
          }
          return ListView(shrinkWrap: true, children: [
            for (final u in open)
              ListTile(
                title: Text(u.name),
                subtitle: Text([
                  '${u.createdAt.day}.${u.createdAt.month}. '
                      '${u.createdAt.hour}:${u.createdAt.minute.toString().padLeft(2, '0')}',
                  if (u.message != null) u.message!,
                ].join(' · ')),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (u.state == UploadState.exportReady) ...[
                    Builder(
                      builder: (c) => IconButton(
                        tooltip: 'Export file',
                        icon: const Icon(Icons.ios_share),
                        onPressed: () => RunExport.export(c, uploads, u),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Uploaded',
                      icon: const Icon(Icons.check),
                      onPressed: () =>
                          RunExport.confirmUploaded(context, uploads, u.id),
                    ),
                  ],
                  if (u.uploadId == null && u.state != UploadState.uploading)
                    IconButton(
                      tooltip: "Don't upload",
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => confirmDiscard(context, uploads, u.id),
                    ),
                ]),
              ),
            const SizedBox(height: 16),
          ]);
        },
      );
}
