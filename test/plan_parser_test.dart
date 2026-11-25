import 'package:flutter_test/flutter_test.dart';
import 'package:interval_runner/calendar/plan_parser.dart';
import 'package:interval_runner/models/workout.dart';
import 'package:interval_runner/util/format.dart';

/// Steps as one readable line each, e.g. "Fast · 400 m · 4:55–5:05 /km".
List<String> steps(Workout w) =>
    w.flatten().map((f) => describeStep(f.step)).toList();

Workout parse(String title, String description) {
  final r = parsePlannedRun(title: title, description: description);
  expect(r, isNotNull, reason: 'could not read "$title"');
  return r!.workout;
}

void main() {
  group('which events are runs', () {
    test('🏃 and 🏁 are runs, 💪 is not', () {
      expect(isRunEvent('🏃 Intervalle: 6×400 m'), isTrue);
      expect(isRunEvent('🏁 Silvesterlauf Peuerbach (6,8 km)'), isTrue);
      expect(isRunEvent('💪 Kraft: Heimworkout 45 min'), isFalse);
      expect(isRunEvent('Meeting'), isFalse);
      expect(cleanTitle('🏃 Intervalle: 6×400 m'), 'Intervalle: 6×400 m');
    });
  });

  group('workout line', () {
    test('exact format from the spec', () {
      final r = parsePlannedRun(
          title: '🏃 Intervals',
          description: 'Some notes\n'
              'Workout: 15min easy; 6x(400m @5:00, 200m jog); 10min easy');
      expect(r!.method, ParseMethod.workoutLine);
      final s = steps(r.workout);
      expect(s.length, 1 + 12 + 1);
      expect(s[0], 'Easy · 15:00');
      expect(s[1], 'Fast · 400 m · 4:55–5:05 /km');
      expect(s[2], 'Jog · 200 m');
      expect(s.last, 'Easy · 10:00');
    });

    test('nested sets, ranges, times and manual steps', () {
      final items = parseWorkoutLine(
          '10min warmup; 3x(4x(80m stride, walk back), 3:00 rest); '
          '2km @4:50-5:00; 5min cooldown')!;
      final w = Workout(name: 'x', items: items);
      final s = steps(w);
      expect(s[0], 'Warm-up · 10:00');
      expect(s[1], 'Stride · 80 m');
      expect(s[2], 'Walk back · until you tap next');
      expect(s[9], 'Rest · 3:00');
      expect(s[s.length - 2], 'Fast · 2 km · 4:50–5:00 /km');
      expect(w.flatten().length, 1 + 3 * (4 * 2 + 1) + 2);
    });

    test('a broken workout line is not guessed', () {
      expect(parseWorkoutLine('6x(400m'), isNull);
      expect(
          parsePlannedRun(
              title: '🏃 Lauf: 5 km locker',
              description: '15 min einlaufen\nWorkout: 6x(400m'),
          isNull);
    });

    test('decimal comma, Windows line ends, seconds', () {
      final r = parsePlannedRun(
          title: '🏃 x',
          description: 'Notes\r\nWorkout: 3x(1,5km @5:40, 90 sek rest)\r\n');
      expect(steps(r!.workout).take(2),
          ['Fast · 1.5 km · 5:35–5:45 /km', 'Rest · 1:30']);
      expect(r.workout.flatten().length, 6);
    });

    test('unknown numbers in a step make the line invalid', () {
      expect(parseWorkoutLine('Einlaufen 15min; 6x(400m, 200m jog)'), isNull);
      expect(parseWorkoutLine('walk back'), isNotNull);
    });
  });

  group('free text: read it fully or not at all', () {
    String one(String desc) => describeItems(parse('🏃 Lauf', desc).items);

    test('variants of intervals', () {
      expect(one('6× 400 Meter schnell, dazwischen 200 m traben'),
          '6 × (400 m fast, 200 m jog)');
      expect(one('8× 1 min schnell, dazwischen 1 min traben'),
          '8 × (1:00 fast, 1:00 jog)');
      expect(one('2 x 15 min zügig, dazwischen 3 min Gehpause'),
          '2 × (15:00 fast, 3:00 rest)');
      expect(one('5× 1000er (~5:15 min/km), dazwischen 2 min traben'),
          '5 × (1 km fast @5:15, 2:00 jog)');
      expect(one('4× 1.000 m @ ~5:20 min/km, dazwischen 1:30 min traben'),
          '4 × (1 km fast @5:20, 1:30 jog)');
      expect(one('6× 400 m, dazwischen 2–3 min traben (~7:00 min/km)'),
          '6 × (400 m fast, 3:00 jog)');
    });

    test('keyword before the number, one-line plans, HTML notes', () {
      expect(one('Einlaufen: 15 min\n6× 400 m\nAuslaufen: 10 min'),
          '15:00 warm-up · 6 × (400 m fast) · 10:00 cool-down');
      expect(
          one('15 min einlaufen, 6× 400 m schnell, dazwischen 200 m '
              'traben, 10 min auslaufen'),
          '15:00 warm-up · 6 × (400 m fast, 200 m jog) · 10:00 cool-down');
      expect(
          one('<ul><li>15 min einlaufen</li><li>6×&nbsp;400 m schnell, '
              'dazwischen 200 m traben</li></ul>10 min auslaufen<br>'),
          '15:00 warm-up · 6 × (400 m fast, 200 m jog) · 10:00 cool-down');
    });

    test('words inside other words and negations', () {
      expect(one('8 km locker in ca. 50 min Wohlfühltempo'), '8 km easy');
      expect(one('7 km im ruhigen Tempo'), '7 km easy');
      expect(one('5 km zügig, aber nicht zu schnell'), '5 km fast');
    });

    test('"die letzten 2 km" splits the run; goals are notes', () {
      expect(
          one('8 km locker. Die letzten 2 km zügig.'), '6 km easy · 2 km fast');
      expect(
          one('7 km locker\nZiel Silvesterlauf: 6,8 km im Wettkampftempo '
              '(5:40 min/km)'),
          '7 km easy');
    });

    test('lines that look like steps but cannot be read give null', () {
      for (final desc in [
        '15 min einlaufen\n6× 400 – 800 – 400 m\n10 min auslaufen',
        '15 min einlaufen\n3 Serien à 4 km irgendwas',
        '6× Hügel hoch, dazwischen 2 Runden traben',
      ]) {
        expect(parsePlannedRun(title: '🏃 Lauf', description: desc), isNull,
            reason: desc);
      }
    });

    test('race without distance ends with a manual race step', () {
      final s = steps(parse('🏁 Halbmarathon Linz', '15 min einlaufen'));
      expect(s.last, 'Race · until you tap next');
    });

    test('skin tone in the title', () {
      expect(cleanTitle('🏃🏽‍♀️ Lauf: 5 km'), 'Lauf: 5 km');
    });
  });

  group('training plan texts (German, from the Training calendar)', () {
    test('6×400 m intervals', () {
      final w = parse(
          '🏃 Intervalle: 6×400 m',
          'Woche 2\n- 15 min einlaufen locker\n'
              '- 6× 400 m schnell (~5:00 min/km), dazwischen 200 m traben\n'
              '- 10 min auslaufen');
      expect(w.name, 'Intervalle: 6×400 m');
      final s = steps(w);
      expect(s.length, 14);
      expect(s[0], 'Warm-up · 15:00');
      expect(s[1], 'Fast · 400 m · 4:55–5:05 /km');
      expect(s[2], 'Jog · 200 m');
      expect(s.last, 'Cool-down · 10:00');
    });

    test('4×1 km with 2 min jog break', () {
      final s = steps(parse(
          '🏃 Intervalle: 4×1 km',
          'Woche 3\n- 15 min einlaufen locker\n'
              '- 4× 1 km @ ~5:20 min/km, dazwischen 2 min Trabpause\n'
              '- 10 min auslaufen'));
      expect(s.length, 10);
      expect(s[1], 'Fast · 1 km · 5:15–5:25 /km');
      expect(s[2], 'Jog · 2:00');
    });

    test('3×1,5 km at race pace', () {
      final s = steps(parse(
          '🏃 Tempo: 3×1,5 km Wettkampftempo',
          'Woche 6 – Umfang runter\n- 15 min einlaufen locker\n'
              '- 3× 1,5 km im Wettkampftempo (~5:40 min/km), dazwischen 2 min Trabpause\n'
              '- 10 min auslaufen'));
      expect(s[1], 'Race pace · 1.5 km · 5:35–5:45 /km');
      expect(s[2], 'Jog · 2:00');
      expect(s.length, 1 + 6 + 1);
    });

    test('3 km tempo run in one go', () {
      final s = steps(parse(
          '🏃 Tempolauf: 3 km Wettkampftempo',
          'Woche 4 (Feiertag)\n- 15 min einlaufen locker\n'
              '- 3 km am Stück im Wettkampftempo (~5:40 min/km)\n'
              '- 10 min auslaufen'));
      expect(s, [
        'Warm-up · 15:00',
        'Race pace · 3 km · 5:35–5:45 /km',
        'Cool-down · 10:00',
      ]);
    });

    test('easy run + strides with walk back', () {
      final s = steps(parse(
          '🏃 Lauf: 5 km locker + Steigerungen',
          'Woche 1 – Einstieg\n5 km locker (6:30–7:00 min/km), danach 4× 80 m '
              'Steigerungen (zügig, nicht sprinten), dazwischen locker '
              'zurückgehen.\nZiel Silvesterlauf: 6,8 km in ~38:30 (5:40 min/km).'));
      expect(s.first, 'Easy · 5 km · 6:30–7:00 /km');
      expect(s[1], 'Stride · 80 m');
      expect(s[2], 'Walk back · until you tap next');
      expect(s.length, 1 + 8);
    });

    test('long run, ignoring the extra sentences', () {
      expect(
          steps(parse(
              '🏃 Langer Lauf: 8 km locker',
              'Woche 3\n8 km locker (6:30–7:00 min/km). Die letzten 1–2 km '
                  'dürfen etwas flotter werden.')),
          ['Easy · 8 km · 6:30–7:00 /km']);
      expect(
          steps(parse(
              '🏃 Langer Lauf: 8 km locker',
              'Woche 2\n8 km locker (6:30–7:00 min/km).\nFalls die Wanderung '
                  'mit Peter stattfindet: Lauf entfällt, die Wanderung zählt '
                  'als lange Einheit.')),
          ['Easy · 8 km · 6:30–7:00 /km']);
    });

    test('race day: warm-up, strides, race at goal pace', () {
      final s = steps(parse(
          '🏁 Silvesterlauf Peuerbach (6,8 km)',
          'Ziel: ~38:30 (5:40 min/km).\n- Startzeit checken und eintragen\n'
              '- 10–15 min einlaufen + 3–4 Steigerungen\n'
              '- Ersten Kilometer nicht zu schnell angehen, ab km 5 zulegen\n'
              'Viel Erfolg! 🎆'));
      expect(s.first, 'Warm-up · 15:00');
      expect(s[1], 'Stride · 80 m');
      expect(s[2], 'Walk back · until you tap next');
      expect(s[s.length - 2], 'Ready at the start · until you tap next');
      expect(s.last, 'Race · 6.8 km · 5:35–5:45 /km');
      expect(s.length, 1 + 8 + 2);
    });

    test('title only, no description', () {
      expect(
          steps(parse('🏃 Langer Lauf: 10 km locker', '')), ['Easy · 10 km']);
    });

    test('nothing readable gives null (user picks a template)', () {
      expect(
          parsePlannedRun(
              title: '🏃 Lauf nach Gefühl', description: 'Einfach genießen!'),
          isNull);
    });
  });
}
