import '../models/workout.dart';

/// 125 -> "2:05", 3725 -> "1:02:05".
String formatDuration(num totalSeconds) {
  final s = totalSeconds.round();
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  final ss = sec.toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
  return '$m:$ss';
}

/// 400 -> "400 m", 1500 -> "1.5 km", 7000 -> "7 km".
String formatDistance(num meters) {
  if (meters < 1000) return '${meters.round()} m';
  final km = meters / 1000;
  final text = km.toStringAsFixed(km >= 10 ? 1 : 2);
  // Trim trailing zeros: "7.00" -> "7", "1.50" -> "1.5".
  return '${text.replaceFirst(RegExp(r'\.?0+$'), '')} km';
}

/// Seconds per km -> "5:00".
String formatPace(num secondsPerKm) => formatDuration(secondsPerKm);

/// "4:55–5:05 /km", or "5:00 /km" if both ends are equal.
String formatPaceRange(PaceRange p) => p.fastest == p.slowest
    ? '${formatPace(p.fastest)} /km'
    : '${formatPace(p.fastest)}–${formatPace(p.slowest)} /km';

/// Parses "m:ss" (or plain minutes "5") into seconds. Returns null if invalid.
int? parseMinSec(String input) {
  final t = input.trim();
  final m = RegExp(r'^(\d{1,3})(?::([0-5]?\d))?$').firstMatch(t);
  if (m == null) return null;
  final minutes = int.parse(m.group(1)!);
  final seconds = m.group(2) == null ? 0 : int.parse(m.group(2)!);
  return minutes * 60 + seconds;
}

/// "400 m", "2:00", "Tap to continue".
String formatEnd(WorkoutStep s) => switch (s.endKind) {
      EndKind.distance => formatDistance(s.value),
      EndKind.time => formatDuration(s.value),
      EndKind.manual => 'until you tap next',
    };

/// One-line summary, e.g. "Fast · 400 m · 4:55–5:05 /km".
String describeStep(WorkoutStep s) => [
      s.displayName,
      formatEnd(s),
      if (s.pace != null) formatPaceRange(s.pace!),
    ].join(' · ');

/// e.g. "~6.9 km · ~47 min".
String describeEstimate(WorkoutEstimate e) =>
    '~${formatDistance((e.meters / 100).round() * 100)} · ~${(e.seconds / 60).round()} min';

/// "1 step", "14 steps".
String formatStepCount(int n) => n == 1 ? '1 step' : '$n steps';

/// "15:00 warm-up · 6 × (400 m fast @5:00, 200 m jog) · 10:00 cool-down"
String describeItems(List<WorkoutItem> items, {String sep = ' · '}) => items
    .map((i) => switch (i) {
          WorkoutStep() => _shortStep(i),
          RepeatBlock() =>
            '${i.count} × (${describeItems(i.items, sep: ', ')})',
        })
    .join(sep);

String _shortStep(WorkoutStep s) {
  final label = s.displayName.toLowerCase();
  final pace = s.pace == null ? '' : ' @${formatPace(s.pace!.middle)}';
  return switch (s.endKind) {
    EndKind.distance => '${formatDistance(s.value)} $label$pace',
    EndKind.time => '${formatDuration(s.value)} $label$pace',
    EndKind.manual => label,
  };
}
