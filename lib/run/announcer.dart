import '../models/workout.dart';
import 'run_engine.dart';

enum CueKind { beep, beepGo, speak }

class Cue {
  const Cue.beep()
      : kind = CueKind.beep,
        text = null;
  const Cue.beepGo()
      : kind = CueKind.beepGo,
        text = null;
  const Cue.speak(String this.text) : kind = CueKind.speak;

  final CueKind kind;
  final String? text;

  @override
  String toString() => kind == CueKind.speak ? 'speak("$text")' : kind.name;
}

/// "400 meters", "1 kilometer", "1.5 kilometers".
String spokenDistance(num meters) {
  if (meters < 1000) return '${meters.round()} meters';
  final km = meters / 1000;
  final text = km.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
  return text == '1' ? '1 kilometer' : '$text kilometers';
}

/// "45 seconds", "2 minutes", "1 minute 30 seconds", "1 hour 5 minutes".
String spokenDuration(num totalSeconds) {
  final s = totalSeconds.round();
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  String unit(int n, String w) => '$n $w${n == 1 ? '' : 's'}';
  return [
    if (h > 0) unit(h, 'hour'),
    if (m > 0) unit(m, 'minute'),
    if (sec > 0 && h == 0) unit(sec, 'second'),
    if (s == 0) '0 seconds',
  ].join(' ');
}

/// 295 -> "4 55", 305 -> "5 oh 5" (reads naturally in text-to-speech).
String spokenPace(num secondsPerKm) {
  final s = secondsPerKm.round();
  final sec = s % 60;
  final secText = sec == 0 ? 'flat' : (sec < 10 ? 'oh $sec' : '$sec');
  return '${s ~/ 60} $secText';
}

String _spokenTarget(PaceRange p) => p.fastest == p.slowest
    ? 'Target ${spokenPace(p.fastest)}.'
    : 'Target ${spokenPace(p.fastest)} to ${spokenPace(p.slowest)}.';

String? _repeatPhrase(FlatStep step, FlatStep? previous) {
  final path = step.repeatPath;
  if (path.isEmpty) return null;
  final prev = previous?.repeatPath ?? const [];
  final same = prev.length == path.length &&
      List.generate(path.length, (i) => prev[i] == path[i]).every((x) => x);
  if (same) return null; // still in the same repetition
  final inner = path.last;
  if (path.length >= 2) {
    final outer = path[path.length - 2];
    return 'Set ${outer.$1} of ${outer.$2}, rep ${inner.$1} of ${inner.$2}.';
  }
  return 'Rep ${inner.$1} of ${inner.$2}.';
}

/// What to say / play for an engine event.
List<Cue> cuesFor(RunEvent e,
    {required String workoutName, required bool useGps}) {
  switch (e) {
    case StepStarted():
      final s = e.step.step;
      final parts = <String>[
        if (e.isFirst) 'Starting $workoutName.',
        if (_repeatPhrase(e.step, e.previous) case final r?) r,
      ];
      switch (s.endKind) {
        case EndKind.distance:
          parts.add('${s.displayName}, ${spokenDistance(s.value)}.');
          if (!useGps) parts.add('Tap next when done.');
        case EndKind.time:
          parts.add('${s.displayName}, ${spokenDuration(s.value)}.');
        case EndKind.manual:
          parts.add('${s.displayName}. Tap next when ready.');
      }
      if (s.pace != null && s.endKind != EndKind.manual && useGps) {
        parts.add(_spokenTarget(s.pace!));
      }
      return [const Cue.beepGo(), Cue.speak(parts.join(' '))];
    case Countdown():
      return const [Cue.beep()];
    case PaceWarning():
      return [
        Cue.speak(e.tooFast
            ? 'Slow down. Pace ${spokenPace(e.pace)}.'
            : 'Speed up. Pace ${spokenPace(e.pace)}.')
      ];
    case AutoPaused():
      return const [Cue.speak('Paused.')];
    case AutoResumed():
      return const [Cue.speak('Resumed.')];
    case WorkoutFinished():
      final r = e.result;
      final dist = r.usedGps ? '${spokenDistance(r.meters)} in ' : '';
      return [
        const Cue.beepGo(),
        Cue.speak(
            'Workout complete. $dist${spokenDuration(r.active.inSeconds)}.'),
      ];
  }
}
