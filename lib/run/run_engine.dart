import 'dart:math';

import '../models/workout.dart';
import 'geo.dart';

// ---------------------------------------------------------------------------
// Events the engine emits; the controller turns them into voice and beeps.
// ---------------------------------------------------------------------------

sealed class RunEvent {
  const RunEvent();
}

class StepStarted extends RunEvent {
  const StepStarted(this.index, this.step, this.previous);
  final int index;
  final FlatStep step;
  final FlatStep? previous;
  bool get isFirst => index == 0;
}

/// [secondsLeft] is 3, 2 or 1 before the current step ends.
class Countdown extends RunEvent {
  const Countdown(this.secondsLeft);
  final int secondsLeft;
}

class PaceWarning extends RunEvent {
  const PaceWarning({
    required this.tooFast,
    required this.pace,
    required this.target,
  });
  final bool tooFast;

  /// Current pace in seconds per km.
  final double pace;
  final PaceRange target;
}

class AutoPaused extends RunEvent {
  const AutoPaused();
}

class AutoResumed extends RunEvent {
  const AutoResumed();
}

class WorkoutFinished extends RunEvent {
  const WorkoutFinished(this.result);
  final RunResult result;
}

// ---------------------------------------------------------------------------
// Results
// ---------------------------------------------------------------------------

class Lap {
  Lap({
    required this.step,
    required this.start,
    required this.end,
    required this.active,
    required this.meters,
    required this.skipped,
    this.avgHeartRate,
    this.maxHeartRate,
  });

  final FlatStep step;
  final DateTime start;
  final DateTime end;

  /// Running time without pauses.
  final Duration active;
  final double meters;

  /// True if the step was ended early with "Next" or "End".
  final bool skipped;

  /// Beats per minute during the step, if a heart rate was measured.
  final int? avgHeartRate;
  final int? maxHeartRate;

  /// Average pace in s/km, or null if too little distance to say.
  double? get avgPace =>
      meters < 20 ? null : active.inMicroseconds / 1e6 / (meters / 1000);

  /// Whether the average pace is inside the step's target (with 3 s grace).
  bool? get hitTarget {
    final p = step.step.pace;
    final a = avgPace;
    if (p == null || a == null) return null;
    return a >= p.fastest - 3 && a <= p.slowest + 3;
  }
}

class TrackPoint {
  const TrackPoint(this.sample, this.lapIndex, this.meters);
  final LocationSample sample;
  final int lapIndex;

  /// Counted run distance (without pauses) at this point.
  final double meters;
}

class RunResult {
  const RunResult({
    required this.workoutName,
    required this.start,
    required this.end,
    required this.laps,
    required this.track,
    required this.meters,
    required this.active,
    required this.usedGps,
    this.pauses = const [],
    this.heartRates = const [],
  });

  final String workoutName;
  final DateTime start;
  final DateTime end;
  final List<Lap> laps;
  final List<TrackPoint> track;
  final double meters;
  final Duration active;
  final bool usedGps;

  /// Paused intervals (start, end); not running time.
  final List<(DateTime, DateTime)> pauses;

  /// Heart rate samples (time, beats per minute), in time order.
  final List<(DateTime, int)> heartRates;

  double? get avgPace =>
      meters < 20 ? null : active.inMicroseconds / 1e6 / (meters / 1000);

  int? get avgHeartRate => averageHeartRate(heartRates);
  int? get maxHeartRate =>
      heartRates.isEmpty ? null : heartRates.map((h) => h.$2).reduce(max);

  /// The heart rate at [t]: the last sample before it, if at most
  /// [maxAge] old.
  int? heartRateAt(DateTime t,
      {Duration maxAge = const Duration(seconds: 15)}) {
    var lo = 0, hi = heartRates.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (heartRates[mid].$1.isAfter(t)) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    if (lo == 0) return null;
    final (at, bpm) = heartRates[lo - 1];
    return t.difference(at) <= maxAge ? bpm : null;
  }
}

int? averageHeartRate(Iterable<(DateTime, int)> samples) {
  if (samples.isEmpty) return null;
  return (samples.map((h) => h.$2).reduce((a, b) => a + b) / samples.length)
      .round();
}

// ---------------------------------------------------------------------------
// Engine
// ---------------------------------------------------------------------------

enum RunState { ready, running, paused, finished }

/// Pure run logic: feed it time ([tick]) and GPS fixes ([onLocation]); it
/// tracks steps, distance, pauses and emits [RunEvent]s. No I/O, no timers,
/// so it can be tested with simulated tracks at any speed.
class RunEngine {
  RunEngine({
    required Workout workout,
    this.useGps = true,
    this.autoPause = false,
  })  : workoutName = workout.name,
        steps = workout.flatten() {
    if (steps.isEmpty) throw ArgumentError('Workout has no steps');
  }

  // Tuning ---------------------------------------------------------------
  /// Fixes less accurate than this are ignored.
  static const maxAccuracyMeters = 25.0;

  /// Fixes implying a faster speed than this are treated as GPS jumps.
  static const maxSpeed = 10.0; // m/s, 1:40 /km
  static const autoPauseBelow = 0.6; // m/s
  static const autoResumeAbove = 1.2; // m/s
  static const autoPauseAfter = Duration(seconds: 4);
  static const paceGrace = 3; // s/km outside the range before warning
  static const paceWarnAfter = Duration(seconds: 8);
  static const paceWarnEvery = Duration(seconds: 40);
  static const paceIgnoreFirst = Duration(seconds: 20);

  /// During distance steps, time is only accounted up to the last GPS fix
  /// (so the distance mark lands at the right moment), unless GPS has been
  /// silent for longer than this.
  static const gpsHold = Duration(seconds: 5);

  /// Below this recent speed, moves smaller than the GPS accuracy count as
  /// jitter.
  static const jitterSpeed = 1.0; // m/s

  /// No pace warnings this close to the end of a step (the 3-2-1 beeps and
  /// the next announcement come first).
  static const paceQuietBeforeEnd = 6.0; // seconds

  final String workoutName;
  final List<FlatStep> steps;
  final bool useGps;
  final bool autoPause;

  RunState state = RunState.ready;
  bool autoPaused = false;
  int index = 0;

  DateTime? startTime;
  DateTime? endTime;

  /// Time up to which everything has been accounted for.
  DateTime? _cursor;

  DateTime? stepStart;
  double stepMeters = 0;
  Duration stepActive = Duration.zero;
  double totalMeters = 0;
  Duration totalActive = Duration.zero;

  final List<Lap> laps = [];
  final List<TrackPoint> track = [];
  final List<(DateTime, DateTime)> pauses = [];
  DateTime? _pauseStart;

  /// Heart rate samples (time, bpm) received during the run.
  final List<(DateTime, int)> heartRates = [];

  LocationSample? _lastFix;
  double _rawMeters = 0; // all movement, also while paused
  final List<(DateTime, double)> _window = [];

  final List<RunEvent> _events = [];
  final Set<int> _countdownDone = {};
  DateTime? _slowSince;
  DateTime? _outsideSince;
  DateTime? _lastPaceWarning;
  DateTime? _paceQuietUntil;

  FlatStep get current => steps[index];
  FlatStep? get next => index + 1 < steps.length ? steps[index + 1] : null;
  bool get _active => state == RunState.running;

  /// Whether the current step can end by itself (distance steps cannot in
  /// treadmill mode; manual steps never do).
  bool get currentEndsAutomatically => switch (current.step.endKind) {
        EndKind.time => true,
        EndKind.distance => useGps,
        EndKind.manual => false,
      };

  /// Events since the last call.
  List<RunEvent> takeEvents() {
    final out = List<RunEvent>.of(_events);
    _events.clear();
    return out;
  }

  // Commands --------------------------------------------------------------

  void start(DateTime now) {
    if (state != RunState.ready) return;
    state = RunState.running;
    startTime = now;
    _cursor = now;
    _beginStep(now);
  }

  void tick(DateTime now) {
    if (state == RunState.ready || state == RunState.finished) return;
    final fix = _lastFix;
    final holdForGps = _active &&
        useGps &&
        current.step.endKind == EndKind.distance &&
        fix != null &&
        now.difference(fix.time) <= gpsHold;
    if (!holdForGps) _advance(now, 0);
    if (state == RunState.finished) return;
    _checkAutoPause(now);
    if (_active) {
      _checkCountdown(now);
      _checkPace(now);
    }
  }

  void onLocation(LocationSample s) {
    if (state == RunState.ready || state == RunState.finished) return;
    if (s.accuracy > maxAccuracyMeters) return;
    // iOS often delivers its last cached position first: ignore anything
    // recorded before the run started.
    if (s.time.isBefore(startTime!.subtract(const Duration(seconds: 2)))) {
      return;
    }
    final last = _lastFix;
    var seg = 0.0;
    if (last != null) {
      final dt = s.time.difference(last.time).inMicroseconds / 1e6;
      if (dt <= 0) return; // out of order / duplicate
      seg = haversineMeters(last.lat, last.lon, s.lat, s.lon);
      if (seg / dt > maxSpeed) return; // GPS jump: drop this fix
      // Standing still: moves within the GPS accuracy are jitter, not
      // distance. The old anchor is kept, so real movement still counts in
      // full once it gets bigger than the accuracy. Off while running.
      final recent = speed(s.time, window: const Duration(seconds: 5));
      final standing = recent == null || recent < jitterSpeed;
      if (standing && seg < max(3.0, s.accuracy)) {
        _window.add((s.time, _rawMeters));
        _trimWindow(s.time);
        final wasRunning = _active;
        _advance(s.time, 0);
        // Keep a point every 10 s while standing, so a rest lap on Strava
        // spans its real duration.
        final lastPoint = track.isEmpty ? null : track.last.sample.time;
        if (useGps &&
            wasRunning &&
            state == RunState.running &&
            (lastPoint == null ||
                s.time.difference(lastPoint) >= const Duration(seconds: 10))) {
          _addAnchorPoint(s.time);
        }
        return;
      }
    }
    _lastFix = s;
    _rawMeters += seg;
    _window.add((s.time, _rawMeters));
    _trimWindow(s.time);
    final wasRunning = _active;
    _advance(s.time, (useGps && _active) ? seg : 0);
    // No track points while paused: Strava then sees the pause as a gap.
    if (useGps && wasRunning) {
      // A fix that finished the workout belongs to the last lap.
      final lap = state == RunState.finished ? laps.length - 1 : laps.length;
      track.add(TrackPoint(s, lap, totalMeters));
    }
  }

  /// A heart rate measurement (AirPods / Apple Watch via Apple Health).
  void onHeartRate(int bpm, DateTime at) {
    if (state == RunState.ready || state == RunState.finished) return;
    if (bpm < 30 || bpm > 240) return; // sensor noise
    if (heartRates.isNotEmpty && at.isBefore(heartRates.last.$1)) return;
    heartRates.add((at, bpm));
  }

  /// The current heart rate, or null if none was measured in the last 15 s.
  int? heartRateAt(DateTime now) {
    if (heartRates.isEmpty) return null;
    final (at, bpm) = heartRates.last;
    return now.difference(at) <= const Duration(seconds: 15) ? bpm : null;
  }

  void pause(DateTime now) {
    if (state != RunState.running) return;
    _advance(now, 0);
    if (state != RunState.running) return;
    state = RunState.paused;
    autoPaused = false;
    _pauseStart = now;
  }

  void resume(DateTime now) {
    if (state != RunState.paused) return;
    _cursor = now; // paused time is not counted
    state = RunState.running;
    if (_pauseStart != null) pauses.add((_pauseStart!, now));
    _pauseStart = null;
    autoPaused = false;
    _slowSince = null;
    // Standing time must not count towards pace: start the pace window over.
    _window.clear();
    _outsideSince = null;
    _paceQuietUntil = now.add(paceIgnoreFirst);
  }

  void _trimWindow(DateTime t) => _window
      .removeWhere((e) => t.difference(e.$1) > const Duration(seconds: 30));

  /// Ends the current step now and moves to the next one.
  void skip(DateTime now) {
    if (state != RunState.running && state != RunState.paused) return;
    _advance(now, 0);
    if (state == RunState.finished) return;
    _endStep(now, skipped: true);
  }

  /// Ends the whole workout now.
  void finish(DateTime now) {
    if (state != RunState.running && state != RunState.paused) return;
    _advance(now, 0);
    if (state == RunState.finished) return;
    laps.add(_lapFor(now, skipped: true));
    _finish(now);
  }

  // Live values for the UI -------------------------------------------------

  /// Average speed (m/s) over the last [window] of GPS fixes; null if there
  /// is not enough data yet. If the last fix is older than 5 s (GPS gap),
  /// returns 0 for display, or null when [gapIsUnknown] (auto-pause must not
  /// mistake a tunnel for standing still).
  double? speed(DateTime now,
      {Duration window = const Duration(seconds: 15),
      bool gapIsUnknown = false}) {
    if (_window.isEmpty) return null;
    final last = _window.last;
    if (now.difference(last.$1) > const Duration(seconds: 5)) {
      return gapIsUnknown ? null : 0;
    }
    final from = last.$1.subtract(window);
    final first = _window.firstWhere((e) => !e.$1.isBefore(from));
    final dt = last.$1.difference(first.$1).inMicroseconds / 1e6;
    if (dt < min(4, window.inSeconds - 1)) return null;
    return (last.$2 - first.$2) / dt;
  }

  /// Current pace in s/km, null if unknown or standing.
  double? pace(DateTime now) {
    final v = speed(now);
    if (v == null || v < 0.3) return null;
    return 1000 / v;
  }

  /// Running time of the current step / whole run, live at [now].
  Duration stepActiveAt(DateTime now) => stepActive + _pending(now);
  Duration totalActiveAt(DateTime now) => totalActive + _pending(now);

  Duration _pending(DateTime now) {
    if (!_active || _cursor == null || !now.isAfter(_cursor!)) {
      return Duration.zero;
    }
    return now.difference(_cursor!);
  }

  /// Seconds left in the current time step, or meters left in a distance step.
  num? get remaining => switch (current.step.endKind) {
        EndKind.time =>
          max(0, current.step.value - stepActive.inMicroseconds / 1e6),
        EndKind.distance =>
          useGps ? max(0, current.step.value - stepMeters) : null,
        EndKind.manual => null,
      };

  RunResult get result => RunResult(
        workoutName: workoutName,
        start: startTime!,
        end: endTime ?? _cursor!,
        laps: List.unmodifiable(laps),
        track: List.unmodifiable(track),
        meters: totalMeters,
        active: totalActive,
        usedGps: useGps,
        pauses: List.unmodifiable(pauses),
        heartRates: List.unmodifiable(heartRates),
      );

  // Internals --------------------------------------------------------------

  /// Moves time forward to [to], spreading [meters] evenly over the interval,
  /// and ends steps exactly where their time or distance runs out.
  void _advance(DateTime to, double meters) {
    if (state == RunState.ready || state == RunState.finished) return;
    final from = _cursor!;
    if (!to.isAfter(from)) {
      if (meters > 0 && _active) _consumeInstant(meters, from);
      return;
    }
    if (!_active) {
      _cursor = to;
      return;
    }
    var t = from;
    var metersLeft = meters;
    while (state == RunState.running && t.isBefore(to)) {
      final span = to.difference(t);
      final spanSec = span.inMicroseconds / 1e6;
      final rate = metersLeft / spanSec;
      final s = current.step;
      final double? untilEnd = switch (s.endKind) {
        EndKind.time => s.value - stepActive.inMicroseconds / 1e6,
        EndKind.distance =>
          (useGps && rate > 0) ? (s.value - stepMeters) / rate : null,
        EndKind.manual => null,
      };
      if (untilEnd == null || untilEnd > spanSec) {
        _accumulate(span, metersLeft);
        t = to;
        metersLeft = 0;
      } else {
        final sec = max(0.0, untilEnd);
        final dt = Duration(microseconds: (sec * 1e6).round());
        final dm = min(metersLeft, rate * sec);
        _accumulate(dt, dm);
        t = t.add(dt);
        metersLeft -= dm;
        _endStep(t, skipped: false);
      }
    }
    _cursor = to;
  }

  /// Distance that arrives without time passing (late GPS fix).
  void _consumeInstant(double meters, DateTime at) {
    var left = meters;
    while (left > 0 &&
        state == RunState.running &&
        useGps &&
        current.step.endKind == EndKind.distance &&
        stepMeters + left >= current.step.value) {
      final dm = current.step.value - stepMeters;
      _accumulate(Duration.zero, dm);
      left -= dm;
      _endStep(at, skipped: false);
    }
    if (state == RunState.running) _accumulate(Duration.zero, left);
  }

  void _accumulate(Duration dt, double dm) {
    stepActive += dt;
    totalActive += dt;
    if (useGps) {
      stepMeters += dm;
      totalMeters += dm;
    }
  }

  void _beginStep(DateTime at) {
    stepStart = at;
    stepMeters = 0;
    stepActive = Duration.zero;
    _countdownDone.clear();
    _outsideSince = null;
    _lastPaceWarning = null;
    if (index > 0 && state == RunState.running) _addAnchorPoint(at);
    _events
        .add(StepStarted(index, current, index > 0 ? steps[index - 1] : null));
  }

  Lap _lapFor(DateTime end, {required bool skipped}) {
    final hr = heartRates
        .where((h) => !h.$1.isBefore(stepStart!) && !h.$1.isAfter(end))
        .toList();
    return Lap(
      step: current,
      start: stepStart!,
      end: end,
      active: stepActive,
      meters: stepMeters,
      skipped: skipped,
      avgHeartRate: averageHeartRate(hr),
      maxHeartRate: hr.isEmpty ? null : hr.map((h) => h.$2).reduce(max),
    );
  }

  void _endStep(DateTime at, {required bool skipped}) {
    laps.add(_lapFor(at, skipped: skipped));
    if (index + 1 < steps.length) {
      index++;
      _beginStep(at);
    } else {
      _finish(at);
    }
  }

  /// A track point at the last known position (no new distance), e.g. at a
  /// lap boundary.
  void _addAnchorPoint(DateTime at) {
    final f = _lastFix;
    if (!useGps || f == null) return;
    if (track.isNotEmpty && at.isBefore(track.last.sample.time)) return;
    track.add(TrackPoint(
      LocationSample(
          time: at,
          lat: f.lat,
          lon: f.lon,
          accuracy: f.accuracy,
          altitude: f.altitude),
      laps.length,
      totalMeters,
    ));
  }

  void _finish(DateTime at) {
    if (_pauseStart != null) {
      pauses.add((_pauseStart!, at));
      _pauseStart = null;
    }
    state = RunState.finished;
    endTime = at;
    _cursor = at;
    _events.add(WorkoutFinished(result));
  }

  void _checkAutoPause(DateTime now) {
    if (!autoPause || !useGps) return;
    final s = current.step;
    final allowed = s.type != StepType.rest && s.endKind != EndKind.manual;
    final v =
        speed(now, window: const Duration(seconds: 5), gapIsUnknown: true);
    if (state == RunState.running && allowed) {
      if (v != null && v < autoPauseBelow) {
        _slowSince ??= now;
        if (now.difference(_slowSince!) >= autoPauseAfter) {
          pause(now);
          autoPaused = true;
          _events.add(const AutoPaused());
        }
      } else {
        _slowSince = null;
      }
    } else if (state == RunState.paused && autoPaused) {
      if (v != null && v > autoResumeAbove) {
        resume(now);
        _events.add(const AutoResumed());
      }
    }
  }

  /// Estimated seconds until the current step ends, if it ends by itself.
  double? _secondsLeft(DateTime now) {
    final s = current.step;
    if (s.endKind == EndKind.time) {
      return s.value - stepActive.inMicroseconds / 1e6;
    }
    if (s.endKind == EndKind.distance && useGps) {
      final v = speed(now, window: const Duration(seconds: 10));
      if (v != null && v > 0.8) {
        return (s.value - stepMeters) / v - _pending(now).inMicroseconds / 1e6;
      }
    }
    return null;
  }

  void _checkCountdown(DateTime now) {
    final s = current.step;
    final tooShort = s.endKind == EndKind.time ? s.value <= 5 : s.value < 30;
    if (tooShort) return;
    final left = _secondsLeft(now);
    if (left == null) return;
    for (final n in const [1, 2, 3]) {
      if (left <= n + 0.05 && !_countdownDone.contains(n)) {
        _events.add(Countdown(n));
        _countdownDone.addAll([for (var k = n; k <= 3; k++) k]);
        return;
      }
    }
  }

  void _checkPace(DateTime now) {
    final target = current.step.pace;
    if (!useGps || target == null || stepActive < paceIgnoreFirst) {
      _outsideSince = null;
      return;
    }
    if (_paceQuietUntil != null && now.isBefore(_paceQuietUntil!)) {
      _outsideSince = null;
      return;
    }
    final p = pace(now);
    if (p == null) return;
    final left = _secondsLeft(now);
    if (left != null && left < paceQuietBeforeEnd) return;
    final tooFast = p < target.fastest - paceGrace;
    final tooSlow = p > target.slowest + paceGrace;
    if (!tooFast && !tooSlow) {
      _outsideSince = null;
      return;
    }
    _outsideSince ??= now;
    final last = _lastPaceWarning;
    if (now.difference(_outsideSince!) >= paceWarnAfter &&
        (last == null || now.difference(last) >= paceWarnEvery)) {
      _events.add(PaceWarning(tooFast: tooFast, pace: p, target: target));
      _lastPaceWarning = now;
    }
  }
}
