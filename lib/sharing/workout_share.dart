import 'package:share_plus/share_plus.dart';

import '../calendar/plan_parser.dart';
import '../models/workout.dart';

/// Opens the iPhone share sheet with [text]. True if it was shown.
/// Replaceable in tests.
Future<bool> Function(String text, String subject) shareTextSheet =
    (text, subject) async {
  final r =
      await SharePlus.instance.share(ShareParams(text: text, subject: subject));
  return r.status != ShareResultStatus.unavailable;
};

/// Sharing workouts with friends as a plain text message (SPEC 2.6). The
/// message holds the same "Workout:" line the calendar uses, so it can be
/// sent with any messenger and pasted into the app (or a calendar event).

/// "15min warmup; 6x(400m fast @4:55-5:05, 200m jog); 10min cooldown"
String formatWorkoutLine(List<WorkoutItem> items) => items
    .map((i) => switch (i) {
          WorkoutStep() => _step(i),
          RepeatBlock() => '${i.count}x(${i.items.map((x) => switch (x) {
                WorkoutStep() => _step(x),
                RepeatBlock() => formatWorkoutLine([x]),
              }).join(', ')})',
        })
    .join('; ');

const _typeWord = {
  StepType.warmUp: 'warmup',
  StepType.easy: 'easy',
  StepType.fast: 'fast',
  StepType.jog: 'jog',
  StepType.rest: 'rest',
  StepType.coolDown: 'cooldown',
};

String _clock(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

String _step(WorkoutStep s) {
  final amount = switch (s.endKind) {
    EndKind.distance => s.value >= 1000 && s.value % 100 == 0
        ? '${(s.value / 1000).toString().replaceFirst(RegExp(r'\.0$'), '')}km'
        : '${s.value}m',
    EndKind.time => s.value < 60
        ? '${s.value}s'
        : s.value % 60 == 0
            ? '${s.value ~/ 60}min'
            : _clock(s.value),
    EndKind.manual => null,
  };
  final pace = s.pace == null
      ? null
      : '@${_clock(s.pace!.fastest)}-${_clock(s.pace!.slowest)}';
  // Names can't contain the separators of the line.
  final name = s.name?.replaceAll(RegExp(r'[;,()"“”„]'), ' ').trim();
  return [
    if (amount != null) amount,
    _typeWord[s.type]!,
    if (pace != null) pace,
    if (name != null && name.isNotEmpty) '"$name"',
  ].join(' ');
}

/// The message sent to a friend.
String shareText(Workout w) => '${w.name}\n'
    'Workout: ${formatWorkoutLine(w.items)}\n'
    '\n'
    'Interval Runner: copy this message, then New workout → '
    'Paste workout.';

/// The workout in a pasted message, or null if there is none.
Workout? workoutFromText(String text) {
  final lines = plainText(text)
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  final at = lines.indexWhere((l) => l.toLowerCase().startsWith('workout:'));
  if (at < 0) return null;
  final items = parseWorkoutLine(lines[at].substring('workout:'.length));
  if (items == null || items.isEmpty) return null;
  final name = at > 0 ? cleanTitle(lines[at - 1]) : '';
  return Workout(
      name: name.isEmpty || name.length > 60 ? 'Shared workout' : name,
      items: items);
}
