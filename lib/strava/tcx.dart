import '../models/workout.dart';
import '../run/run_engine.dart';
import '../util/format.dart';

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _time(DateTime t) => t.toUtc().toIso8601String();

String _num(num v, [int digits = 1]) => v.toStringAsFixed(digits);

/// Builds a Garmin TCX file from a finished run: one `<Lap>` per workout step,
/// so Strava shows each interval as its own lap.
///
/// Runs without GPS (treadmill) get time-only track points every 10 s.
String buildTcx(RunResult r) {
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<TrainingCenterDatabase '
        'xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2" '
        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">')
    ..writeln('  <Activities>')
    ..writeln('    <Activity Sport="Running">')
    ..writeln('      <Id>${_time(r.start)}</Id>');

  var lapStartMeters = 0.0;
  for (var i = 0; i < r.laps.length; i++) {
    final lap = r.laps[i];
    final s = lap.step.step;
    final resting = s.type == StepType.rest || s.type == StepType.jog;
    b
      ..writeln('      <Lap StartTime="${_time(lap.start)}">')
      ..writeln('        <TotalTimeSeconds>'
          '${_num(lap.active.inMilliseconds / 1000)}</TotalTimeSeconds>')
      ..writeln('        <DistanceMeters>${_num(lap.meters)}</DistanceMeters>');
    if (lap.avgHeartRate != null) {
      b
        ..writeln('        <AverageHeartRateBpm><Value>${lap.avgHeartRate}'
            '</Value></AverageHeartRateBpm>')
        ..writeln('        <MaximumHeartRateBpm><Value>${lap.maxHeartRate}'
            '</Value></MaximumHeartRateBpm>');
    }
    b
      ..writeln(
          '        <Intensity>${resting ? 'Resting' : 'Active'}</Intensity>')
      ..writeln('        <TriggerMethod>Manual</TriggerMethod>')
      ..writeln('        <Track>');

    final points = r.track.where((p) => p.lapIndex == i).toList();
    if (points.isNotEmpty) {
      for (final p in points) {
        b
          ..writeln('          <Trackpoint>')
          ..writeln('            <Time>${_time(p.sample.time)}</Time>')
          ..writeln('            <Position>')
          ..writeln('              <LatitudeDegrees>'
              '${p.sample.lat.toStringAsFixed(7)}</LatitudeDegrees>')
          ..writeln('              <LongitudeDegrees>'
              '${p.sample.lon.toStringAsFixed(7)}</LongitudeDegrees>')
          ..writeln('            </Position>');
        if (p.sample.altitude != null) {
          b.writeln('            <AltitudeMeters>'
              '${_num(p.sample.altitude!)}</AltitudeMeters>');
        }
        b.writeln(
            '            <DistanceMeters>${_num(p.meters)}</DistanceMeters>');
        _heartRate(b, r, p.sample.time);
        b.writeln('          </Trackpoint>');
      }
    } else {
      // No GPS in this lap: time-only points every 10 s of running time, so
      // the lap has its duration. Pauses are left out (a gap for Strava).
      final activeMs = lap.active.inMilliseconds;
      var doneMs = 0;
      for (final (from, to) in _activeSegments(lap, r.pauses)) {
        final segMs = to.difference(from).inMilliseconds;
        final steps = (segMs / 10000).ceil().clamp(1, 100000);
        for (var k = 0; k <= steps; k++) {
          final ms = k == steps ? segMs : k * 10000;
          final t = from.add(Duration(milliseconds: ms));
          final m = lapStartMeters +
              (activeMs == 0 ? 0 : lap.meters * (doneMs + ms) / activeMs);
          b
            ..writeln('          <Trackpoint>')
            ..writeln('            <Time>${_time(t)}</Time>')
            ..writeln(
                '            <DistanceMeters>${_num(m)}</DistanceMeters>');
          _heartRate(b, r, t);
          b.writeln('          </Trackpoint>');
        }
        doneMs += segMs;
      }
    }
    b
      ..writeln('        </Track>')
      ..writeln('        <Notes>${_esc(lapLabel(lap))}</Notes>')
      ..writeln('      </Lap>');
    lapStartMeters += lap.meters;
  }

  b
    ..writeln('      <Creator xsi:type="Device_t">')
    ..writeln('        <Name>Interval Runner</Name>')
    ..writeln('        <UnitId>0</UnitId>')
    ..writeln('        <ProductID>0</ProductID>')
    ..writeln('        <Version><VersionMajor>1</VersionMajor>'
        '<VersionMinor>0</VersionMinor></Version>')
    ..writeln('      </Creator>')
    ..writeln('    </Activity>')
    ..writeln('  </Activities>')
    ..writeln('</TrainingCenterDatabase>');
  return b.toString();
}

void _heartRate(StringBuffer b, RunResult r, DateTime t) {
  final bpm = r.heartRateAt(t);
  if (bpm != null) {
    b.writeln('            <HeartRateBpm><Value>$bpm</Value></HeartRateBpm>');
  }
}

/// The parts of [lap] that are not inside a pause.
List<(DateTime, DateTime)> _activeSegments(
    Lap lap, List<(DateTime, DateTime)> pauses) {
  var segs = [(lap.start, lap.end)];
  for (final (ps, pe) in pauses) {
    final next = <(DateTime, DateTime)>[];
    for (final (s, e) in segs) {
      if (!pe.isAfter(s) || !ps.isBefore(e)) {
        next.add((s, e)); // no overlap
        continue;
      }
      if (ps.isAfter(s)) next.add((s, ps));
      if (pe.isBefore(e)) next.add((pe, e));
    }
    segs = next;
  }
  return segs.isEmpty ? [(lap.start, lap.start)] : segs;
}

/// "Fast · Rep 2/6" or "Warm-up".
String lapLabel(Lap lap) => [
      lap.step.step.displayName,
      if (lap.step.repeatLabel.isNotEmpty) lap.step.repeatLabel,
    ].join(' · ');

/// Activity description: one line per fast step, e.g.
/// "Rep 1/6: 400 m in 1:38 (4:05 /km) ✓".
String buildDescription(RunResult r) {
  final lines = <String>[];
  for (final lap in r.laps) {
    final s = lap.step.step;
    if (s.type != StepType.fast) continue;
    final label =
        lap.step.repeatLabel.isNotEmpty ? lap.step.repeatLabel : s.displayName;
    final pace = lap.avgPace;
    final hit = lap.hitTarget;
    lines.add([
      '$label:',
      if (r.usedGps) '${formatDistance(lap.meters)} in',
      formatDuration(lap.active.inSeconds),
      if (pace != null && r.usedGps) '(${formatPace(pace)} /km)',
      if (hit != null) hit ? '✓' : '✗',
      if (lap.avgHeartRate != null) '♥ ${lap.avgHeartRate}',
    ].join(' '));
  }
  lines.add('');
  lines.add('Recorded with Interval Runner');
  return lines.join('\n').trim();
}
