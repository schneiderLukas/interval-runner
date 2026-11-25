import 'dart:convert';

import 'package:flutter/material.dart';

import '../calendar/training_plan.dart';
import '../data/settings.dart';
import '../data/workout_repository.dart';
import '../models/templates.dart';
import '../models/workout.dart';
import '../util/format.dart';
import 'editor_screen.dart';
import 'run_setup_sheet.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "Tue 2 Dec"
String formatDay(DateTime d) =>
    '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';

/// A workout already saved from this plan (same name and steps), if any.
Workout? savedCopyOf(WorkoutRepository repo, Workout planned) {
  final steps = jsonEncode([for (final i in planned.items) _noIds(i.toJson())]);
  for (final w in repo.workouts) {
    if (w.name == planned.name &&
        jsonEncode([for (final i in w.items) _noIds(i.toJson())]) == steps) {
      return w;
    }
  }
  return null;
}

Object? _noIds(Object? j) => switch (j) {
      Map() => {
          for (final e in j.entries)
            if (e.key != 'id') e.key: _noIds(e.value)
        },
      List() => [for (final x in j) _noIds(x)],
      _ => j,
    };

/// Today's planned run from the training calendar, with a Start button.
class TodayCard extends StatelessWidget {
  const TodayCard({
    super.key,
    required this.plan,
    required this.repo,
    required this.settings,
    required this.openSettings,
  });

  final TrainingPlan plan;
  final WorkoutRepository repo;
  final AppSettings settings;
  final VoidCallback openSettings;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: plan,
      builder: (context, _) {
        switch (plan.state) {
          case PlanState.notSetUp:
            return _Shell(
              key: const Key('today-setup'),
              icon: Icons.event_available,
              title: "Today's run from your calendar",
              children: [
                const Text('Show the planned run from your training '
                    'calendar here and start it with one tap.'),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.tonal(
                    key: const Key('today-set-up'),
                    onPressed: openSettings,
                    child: const Text('Set up'),
                  ),
                ),
              ],
            );
          case PlanState.noAccess:
            return _Shell(
              icon: Icons.event_busy,
              title: 'No calendar access',
              children: [
                const Text('Allow it in the iPhone Settings → Apps → '
                    'Interval Runner → Calendars → Full Access.'),
                TextButton(
                    key: const Key('today-retry-access'),
                    onPressed: plan.requestAccessAndRefresh,
                    child: const Text('Try again')),
              ],
            );
          case PlanState.calendarMissing:
            return _Shell(
              key: const Key('today-calendar-missing'),
              icon: Icons.event_busy,
              title: 'Training calendar not found',
              children: [
                Text('"${plan.calendarName ?? 'Training'}" is no longer on '
                    'this iPhone. Choose it again in Settings.'),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                      onPressed: openSettings,
                      child: const Text('Open settings')),
                ),
              ],
            );
          case PlanState.loading:
            return const _Shell(
              icon: Icons.event,
              title: 'Reading your training plan…',
              children: [LinearProgressIndicator()],
            );
          case PlanState.error:
            return _Shell(
              icon: Icons.error_outline,
              title: 'Training plan',
              children: [
                Text(plan.error ?? 'Could not read the calendar.'),
                TextButton(
                    onPressed: plan.refresh, child: const Text('Try again')),
              ],
            );
          case PlanState.ready:
            final today = plan.today;
            if (today.isNotEmpty) {
              return Column(children: [
                for (final r in today)
                  _RunCard(
                      run: r,
                      heading: r.allDay
                          ? 'Today'
                          : 'Today ${r.start.hour}:${r.start.minute.toString().padLeft(2, '0')}',
                      repo: repo,
                      settings: settings),
              ]);
            }
            final next = plan.next;
            return _Shell(
              key: const Key('today-rest-day'),
              icon: Icons.self_improvement,
              title: 'No run planned today',
              children: [
                Text(next == null
                    ? 'Nothing planned in the next 7 days.'
                    : 'Next: ${formatDay(next.start)} · ${next.name}'),
                if (next?.parsed != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => startRun(
                          context, next!.parsed!.workout.copyFresh(), settings),
                      child: const Text('Start it now anyway'),
                    ),
                  ),
              ],
            );
        }
      },
    );
  }
}

class _RunCard extends StatelessWidget {
  const _RunCard({
    required this.run,
    required this.heading,
    required this.repo,
    required this.settings,
  });
  final PlannedRun run;
  final String heading;
  final WorkoutRepository repo;
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final parsed = run.parsed;
    final theme = Theme.of(context);
    return _Shell(
      key: Key('today-run-${run.title}'),
      icon: Icons.directions_run,
      title: heading,
      children: [
        Text(run.name,
            key: const Key('today-name'), style: theme.textTheme.titleLarge),
        const SizedBox(height: 4),
        if (parsed != null) ...[
          Text(describeItems(parsed.workout.items),
              key: const Key('today-steps')),
          const SizedBox(height: 2),
          Text(describeEstimate(parsed.workout.estimate()),
              style: theme.textTheme.bodySmall),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                key: const Key('today-start'),
                icon: const Icon(Icons.play_arrow),
                label: const Text('Start'),
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48)),
                onPressed: () =>
                    startRun(context, parsed.workout.copyFresh(), settings),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              key: const Key('today-edit'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: () async {
                // Tapping Edit again opens the same saved copy.
                final saved = savedCopyOf(repo, parsed.workout);
                final copy = saved ?? parsed.workout.copyFresh();
                if (saved == null) await repo.upsert(copy);
                if (!context.mounted) return;
                Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => EditorScreen(
                        repo: repo, settings: settings, workout: copy)));
              },
              child: const Text('Edit'),
            ),
          ]),
        ] else ...[
          Text("Couldn't read the steps of this plan.",
              style: TextStyle(color: theme.colorScheme.error)),
          if ((run.description ?? '').trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(run.description!.trim(),
                  maxLines: 3, overflow: TextOverflow.ellipsis),
            ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonal(
              key: const Key('today-pick'),
              onPressed: () => _pickWorkout(context),
              child: const Text('Pick a workout'),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _pickWorkout(BuildContext context) async {
    final chosen = await showModalBottomSheet<Workout>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (ctx, scroll) => ListView(controller: scroll, children: [
          if (repo.workouts.isNotEmpty) ...[
            const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Text('My workouts')),
            for (final w in repo.workouts)
              ListTile(
                title: Text(w.name),
                subtitle: Text(describeEstimate(w.estimate())),
                onTap: () => Navigator.pop(ctx, w),
              ),
          ],
          const Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Text('Templates')),
          for (final t in builtInTemplates)
            ListTile(
              title: Text(t.title),
              subtitle: Text(t.subtitle),
              onTap: () => Navigator.pop(ctx, t.build()),
            ),
        ]),
      ),
    );
    if (chosen == null || !context.mounted) return;
    await startRun(context, chosen.copyFresh(name: run.name), settings);
  }
}

class _Shell extends StatelessWidget {
  const _Shell({
    super.key,
    required this.icon,
    required this.title,
    required this.children,
  });
  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(icon, size: 20, color: scheme.onSecondaryContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(title,
                  style: Theme.of(context)
                      .textTheme
                      .labelLarge
                      ?.copyWith(color: scheme.onSecondaryContainer)),
            ),
          ]),
          const SizedBox(height: 6),
          ...children,
        ]),
      ),
    );
  }
}
