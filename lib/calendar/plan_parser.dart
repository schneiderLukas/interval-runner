import '../models/workout.dart';

/// How a calendar event was turned into a workout.
enum ParseMethod {
  /// The exact "Workout: …" line (SPEC 2.5).
  workoutLine,

  /// Read from the free text (German or English) of the event.
  text,
}

class ParseResult {
  const ParseResult(this.workout, this.method);
  final Workout workout;
  final ParseMethod method;
}

/// Only events whose title starts with 🏃 (run) or 🏁 (race) are runs.
bool isRunEvent(String title) {
  final t = title.trimLeft();
  return t.startsWith('🏃') || t.startsWith('🏁');
}

bool isRaceEvent(String title) => title.trimLeft().startsWith('🏁');

/// "🏃 Intervalle: 6×400 m" -> "Intervalle: 6×400 m". Also strips skin tones
/// and gender signs ("🏃🏽‍♀️").
String cleanTitle(String title) => title
    .replaceAll(
        RegExp(r'^[\s🏃🏁\u{FE0F}\u{200D}♂♀\u{1F3FB}-\u{1F3FF}]+',
            unicode: true),
        '')
    .trim();

/// Calendar notes may come as HTML (Google): turn them into plain lines.
String plainText(String text) {
  String tags(String s) => s
      .replaceAll(RegExp(r'<\s*br\s*/?\s*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<\s*li[^>]*>', caseSensitive: false), '\n- ')
      .replaceAll(
          RegExp(r'<\s*/\s*(p|div|li|ul|ol|h\d)\s*>', caseSensitive: false),
          '\n')
      .replaceAll(RegExp(r'<[^>]{1,200}>'), '');
  var s = tags(text.replaceAll('\r\n', '\n').replaceAll('\r', '\n'));
  s = s
      .replaceAll(RegExp(r'&nbsp;| ', caseSensitive: false), ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');
  return tags(s); // tags that were escaped before
}

final _workoutLineRe =
    RegExp(r'^\s*workout\s*:\s*(.+?)\s*$', caseSensitive: false);

/// Turns a calendar event into a workout, or null if it could not be read
/// completely (then the app shows the text and lets you pick a workout;
/// a wrong workout would be worse than none).
ParseResult? parsePlannedRun({required String title, String? description}) {
  final name = cleanTitle(title);
  final lines = plainText(description ?? '').split('\n');

  // 1. The exact workout line wins. If it's there but broken, don't guess.
  for (final line in lines) {
    final m = _workoutLineRe.firstMatch(line);
    if (m != null) {
      final items = parseWorkoutLine(m.group(1)!);
      if (items == null || items.isEmpty) return null;
      return ParseResult(
          Workout(name: name, items: items), ParseMethod.workoutLine);
    }
  }

  // 2. Free text.
  final race = isRaceEvent(title);
  final text = _TextReader();
  for (final line in lines) {
    text.line(line);
  }
  if (text.unread) return null;
  final items = text.out;
  if (race) {
    if (items.isNotEmpty) {
      items.add(WorkoutStep.manual(StepType.rest, name: 'Ready at the start'));
    }
    items.add(_raceStep(title, lines));
  }
  if (items.isEmpty) {
    // 3. Last try: the title ("Langer Lauf: 7 km locker").
    final afterColon =
        name.contains(':') ? name.substring(name.indexOf(':') + 1) : name;
    final t = _TextReader()..line(afterColon);
    if (t.unread) return null;
    items.addAll(t.out);
  }
  if (items.isEmpty) return null;
  return ParseResult(Workout(name: name, items: items), ParseMethod.text);
}

// ---------------------------------------------------------------------------
// Amounts: "400 m", "1,5 km", "1.000 m", "15 min", "1:30 min", "90 s"
// ---------------------------------------------------------------------------

enum _Unit { meters, seconds }

const _units = r'(km|kilometer|metern|meters?|metres?|m|minuten|minutes?|mins?|'
    r'sekunden|seconds?|sek|secs?|s|stunden?|std|h)';
const _number = r'\d+(?:[.,:]\d+)?';

/// After a unit: not "4 Sätze", not a pace ("min/km").
const _unitEnd = r'\b(?![äöüßÄÖÜ])(?!\s*/)';

/// An amount, or a range ("10–15 min": the upper end counts).
final _amountRe = RegExp(
    '($_number)(?:\\s*[–-]\\s*($_number))?\\s*$_units$_unitEnd',
    caseSensitive: false);

({_Unit unit, int value})? _amountOf(Match m) {
  final unit = m.group(3)!.toLowerCase();
  final raw = m.group(2) ?? m.group(1)!;
  final isMeters = unit.startsWith('m') && !unit.startsWith('min');
  if (raw.contains(':')) {
    // "1:30 min"
    if (!unit.startsWith('min')) return null;
    final p = raw.split(':');
    return (unit: _Unit.seconds, value: int.parse(p[0]) * 60 + int.parse(p[1]));
  }
  double v;
  if (isMeters && RegExp(r'^\d{1,2}[.,]\d{3}$').hasMatch(raw)) {
    v = double.parse(raw.replaceAll(RegExp(r'[.,]'), '')); // "1.000 m"
  } else {
    v = double.parse(raw.replaceAll(',', '.'));
  }
  if (unit == 'km' || unit.startsWith('kilo')) {
    return (unit: _Unit.meters, value: (v * 1000).round());
  }
  if (isMeters) return (unit: _Unit.meters, value: v.round());
  if (unit.startsWith('min')) {
    return (unit: _Unit.seconds, value: (v * 60).round());
  }
  if (unit.startsWith('st') || unit == 'h') {
    return (unit: _Unit.seconds, value: (v * 3600).round());
  }
  return (unit: _Unit.seconds, value: v.round());
}

WorkoutStep _stepOf(({_Unit unit, int value}) a, StepType type,
        {PaceRange? pace, String? name}) =>
    a.unit == _Unit.meters
        ? WorkoutStep.distance(type, a.value, pace: pace, name: name)
        : WorkoutStep.time(type, a.value, pace: pace, name: name);

// ---------------------------------------------------------------------------
// Workout line: "15min easy; 6x(400m @5:00, 200m jog); 10min easy"
// ---------------------------------------------------------------------------

/// Parses the compact workout format. Returns null if it is malformed.
List<WorkoutItem>? parseWorkoutLine(String text) {
  final p = _LineParser(text);
  try {
    final items = p.items();
    p.skipSpaces();
    if (!p.atEnd) return null;
    return items;
  } on FormatException {
    return null;
  }
}

class _LineParser {
  _LineParser(this.s);
  final String s;
  int i = 0;

  bool get atEnd => i >= s.length;
  String get ch => s[i];

  void skipSpaces() {
    while (!atEnd && s[i].trim().isEmpty) {
      i++;
    }
  }

  List<WorkoutItem> items() {
    final out = <WorkoutItem>[];
    while (true) {
      skipSpaces();
      if (atEnd || ch == ')') break;
      out.add(item());
      skipSpaces();
      if (!atEnd && (ch == ';' || ch == ',')) {
        i++;
        continue;
      }
      break;
    }
    return out;
  }

  bool _isDigit(int at) =>
      at >= 0 && at < s.length && RegExp(r'\d').hasMatch(s[at]);

  WorkoutItem item() {
    final rep =
        RegExp(r'(\d+)\s*[x×]\s*\(', caseSensitive: false).matchAsPrefix(s, i);
    if (rep != null) {
      i = rep.end;
      final inner = items();
      skipSpaces();
      if (atEnd || ch != ')') throw const FormatException('missing )');
      i++;
      final count = int.parse(rep.group(1)!);
      if (count < 1 || inner.isEmpty) throw const FormatException('empty');
      return RepeatBlock(count: count, items: inner);
    }
    final start = i;
    var depth = 0;
    while (!atEnd) {
      final c = ch;
      if (c == '(') depth++;
      if (c == ')') {
        if (depth == 0) break;
        depth--;
      }
      // "1,5km" is a number, not two steps.
      final decimalComma = c == ',' && _isDigit(i - 1) && _isDigit(i + 1);
      if ((c == ';' || c == ',') && depth == 0 && !decimalComma) break;
      i++;
    }
    final step = _parseStepText(s.substring(start, i));
    if (step == null) throw const FormatException('bad step');
    return step;
  }
}

final _paceAt = RegExp(r'@\s*~?\s*(\d+:\d{2})(?:\s*[-–]\s*(\d+:\d{2}))?'
    r'(?:\s*(?:min)?\s*/\s*km)?');
final _clockAmount = RegExp(r'^(\d+):(\d{2})(?!\s*/)');

/// "400m @5:00", "200m jog", "15min easy", "2:00 jog", "walk back",
/// '80m fast "Stride"' (a name in quotes).
WorkoutStep? _parseStepText(String raw) {
  var t = raw.trim();
  if (t.isEmpty) return null;
  String? quoted;
  final qm = RegExp(r'["“„]([^"“”„]*)["”“]').firstMatch(t);
  if (qm != null) {
    quoted = qm.group(1)!.trim();
    t = t.replaceRange(qm.start, qm.end, ' ').trim();
    if (quoted.isEmpty) quoted = null;
  }
  PaceRange? pace;
  final pm = _paceAt.firstMatch(t);
  if (pm != null) {
    pace = _paceRange(pm.group(1)!, pm.group(2));
    t = t.replaceRange(pm.start, pm.end, ' ').trim();
  }
  ({_Unit unit, int value})? amount;
  var rest = t;
  final am = _amountRe.matchAsPrefix(t);
  final clock = _clockAmount.matchAsPrefix(t);
  if (am != null) {
    amount = _amountOf(am);
    if (amount == null) return null;
    rest = t.substring(am.end);
  } else if (clock != null) {
    amount = (
      unit: _Unit.seconds,
      value: int.parse(clock.group(1)!) * 60 + int.parse(clock.group(2)!)
    );
    rest = t.substring(clock.end);
  }
  final words = rest.trim().toLowerCase();
  final kind = _kindOf(words);
  if (amount == null) {
    // No amount: a manual step ("walk back"). Numbers we couldn't read
    // ("30 sekunden pause" typo'd, "Einlaufen 15min") are an error.
    if ((words.isEmpty && quoted == null) || RegExp(r'\d').hasMatch(words)) {
      return null;
    }
    return WorkoutStep.manual(kind?.type ?? StepType.rest,
        name: quoted ??
            kind?.name ??
            (_typeWords.contains(words) || words.isEmpty
                ? null
                : _capitalize(words)));
  }
  if (RegExp(r'\d').hasMatch(words)) return null;
  final type = kind?.type ?? (pace != null ? StepType.fast : StepType.easy);
  return _stepOf(amount, type, pace: pace, name: quoted ?? kind?.name);
}

/// The plain step types of the workout line ("15min warmup", "rest").
const _typeWords = {'warmup', 'easy', 'fast', 'jog', 'rest', 'cooldown'};

// ---------------------------------------------------------------------------
// Free text (the training plan's German descriptions, English works too)
// ---------------------------------------------------------------------------

class _Kind {
  const _Kind(this.type, [this.name]);
  final StepType type;
  final String? name;
}

/// Word (start) -> step kind. Checked in this order (first match wins).
/// Words must start a word: "angehen" is not "gehen", "Wohlfühltempo" is not
/// "tempo".
final _kinds = <(RegExp, _Kind)>[
  for (final (pattern, kind) in const [
    (r'zurück\s*gehen|walk back', _Kind(StepType.rest, 'Walk back')),
    (r'steigerung|strides?\b', _Kind(StepType.fast, 'Stride')),
    (r'wettkampftempo|renntempo|race pace', _Kind(StepType.fast, 'Race pace')),
    (r'wettkampf|race\b', _Kind(StepType.fast, 'Race')),
    (r'einlaufen|aufwärmen|warm', _Kind(StepType.warmUp)),
    (r'auslaufen|cool', _Kind(StepType.coolDown)),
    (r'trab|jog', _Kind(StepType.jog)), // traben, Trabpause
    (r'gehpause|gehen\b|pause|rest\b|walk', _Kind(StepType.rest)),
    (
      r'locker|ruhig|gleichmäßig|langsam|entspannt|wohlfühl|easy',
      _Kind(StepType.easy)
    ),
    (r'schnell|zügig|flott|sprint|fast\b|tempo', _Kind(StepType.fast)),
  ])
    (RegExp('(?<![a-zäöüß])(?:$pattern)', caseSensitive: false), kind),
];

/// "nicht zu schnell" is not a fast step.
final _negation =
    RegExp(r'\bnicht\s+(?:zu\s+|so\s+)?[\wäöüß]+', caseSensitive: false);

_Kind? _kindOf(String text) {
  final t = text.replaceAll(_negation, ' ');
  for (final (re, kind) in _kinds) {
    if (re.hasMatch(t)) return kind;
  }
  return null;
}

/// "~5:00 min/km", "6:30–7:00 min/km", "@ ~5:20 min/km"
final _textPace = RegExp(
    r'(?:@\s*)?~?\s*(\d{1,2}:\d{2})(?:\s*[–-]\s*(\d{1,2}:\d{2}))?\s*(?:min)?\s*/\s*km',
    caseSensitive: false);

PaceRange? _paceIn(String text) {
  final m = _textPace.firstMatch(text);
  return m == null ? null : _paceRange(m.group(1)!, m.group(2));
}

PaceRange _paceRange(String a, String? b) {
  int sec(String x) {
    final p = x.split(':');
    return int.parse(p[0]) * 60 + int.parse(p[1]);
  }

  if (b == null) return PaceRange.around(sec(a));
  final x = sec(a), y = sec(b);
  return PaceRange(x < y ? x : y, x < y ? y : x);
}

final _repeatHead = RegExp(r'(\d+)\s*[×x]\s*', caseSensitive: false);
final _thousander = RegExp(r'(\d+)er\b'); // "1000er"
final _stridesNoDistance = RegExp(
    r'(\d+)(?:\s*[–-]\s*(\d+))?\s*(?:steigerung|strides?)',
    caseSensitive: false);

/// Lines that are notes, not steps: goals and pacing advice.
final _note = RegExp(
    r'^(?:ziel|goal|tipp|hinweis|note)\b|^(?:die\s+)?(?:ersten|first)\b|'
    r'^ab\s+(?:km|kilometer)\b',
    caseSensitive: false);
final _lastPart = RegExp(
    r'^(?:die\s+)?(?:letzten|last)\s+(\d+(?:[.,]\d+)?)\s*km\b(.*)$',
    caseSensitive: false);
final _vagueLast =
    RegExp(r'^(?:die\s+)?(?:letzten|last)\b', caseSensitive: false);

/// Something that looks like a step: an amount with a unit, "N×", "1000er".
/// Paces ("5:00 min/km") and clock times ("38:30") don't count.
final _looksLikeStep = RegExp(
    '\\d+\\s*[×x]\\s*\\d|\\d+er\\b|$_number\\s*$_units$_unitEnd',
    caseSensitive: false);

/// Reads the description line by line. [unread] is set when a line looks
/// like a step but could not be read.
class _TextReader {
  final out = <WorkoutItem>[];
  bool unread = false;

  void line(String raw) {
    final l = raw.replaceFirst(RegExp(r'^\s*[-•*–]\s*'), '').trim();
    if (l.isEmpty || _note.hasMatch(l)) return;
    // Segments: "danach", "dann", "+", ", 6× …" and sentence ends.
    final segments = l.split(
        RegExp(r',\s*(?:danach|dann|then|afterwards|anschließend)\s+|\s+\+\s+|'
            r',\s+(?=\d)|(?<=\.)\s+(?=[A-ZÄÖÜ])|;\s*'));
    for (final seg in segments) {
      final s = seg.trim().replaceFirst(RegExp(r'^(?:und|and)\s+'), '');
      if (s.isEmpty || _note.hasMatch(s)) continue;
      if (!_segment(s) &&
          _looksLikeStep.hasMatch(s.replaceAll(_textPace, ''))) {
        unread = true;
      }
    }
  }

  /// True if the segment gave a step (or is a known note).
  bool _segment(String s) {
    // "Die letzten 2 km zügig": the end of the run before is faster.
    final last = _lastPart.firstMatch(s);
    if (last != null) return _lastKm(last);
    if (_vagueLast.hasMatch(s)) return true; // "die letzten 1–2 km flotter"

    // A pyramid "400 – 800 – 400 m" isn't supported.
    if (RegExp(r'\d+\s*[–-]\s*\d+\s*[–-]\s*\d+').hasMatch(s)) return false;

    final rep = _repeatHead.firstMatch(s);
    if (rep != null) return _repeat(s, rep);

    // "3–4 Steigerungen" without a distance: 80 m strides.
    final strides = _stridesNoDistance.firstMatch(s);
    if (strides != null) {
      final count = int.parse(strides.group(2) ?? strides.group(1)!);
      out.add(RepeatBlock(count: count, items: [
        WorkoutStep.distance(StepType.fast, 80, name: 'Stride'),
        WorkoutStep.manual(StepType.rest, name: 'Walk back'),
      ]));
      return true;
    }

    // "15 min einlaufen locker", "Einlaufen: 15 min", "7 km gleichmäßig locker"
    final noPace = s.replaceAll(_textPace, ' ');
    final am = _amountRe.firstMatch(noPace);
    if (am == null) return false;
    final amount = _amountOf(am);
    final kind = _kindOf(noPace);
    if (amount == null || kind == null) return false;
    final warmOrCool =
        kind.type == StepType.warmUp || kind.type == StepType.coolDown;
    out.add(_stepOf(amount, kind.type,
        pace: warmOrCool ? null : _paceIn(s), name: kind.name));
    return true;
  }

  bool _repeat(String s, RegExpMatch rep) {
    final count = int.parse(rep.group(1)!);
    final cut = s.toLowerCase().indexOf('dazwischen');
    final head = cut < 0 ? s : s.substring(0, cut);
    final after = head.substring(rep.end);
    ({_Unit unit, int value})? amount;
    final th = _thousander.matchAsPrefix(after);
    if (th != null) {
      amount = (unit: _Unit.meters, value: int.parse(th.group(1)!));
    } else {
      final am = _amountRe.matchAsPrefix(after);
      if (am != null) amount = _amountOf(am);
    }
    if (amount == null || count < 1) return false;
    final kind = _kindOf(head.substring(rep.start).replaceAll(_textPace, ' '));
    final work = _stepOf(amount, kind?.type ?? StepType.fast,
        pace: _paceIn(head), name: kind?.name);
    WorkoutStep? recovery;
    if (cut >= 0) {
      recovery = _recoveryStep(s.substring(cut + 'dazwischen'.length));
      if (recovery == null) return false;
    }
    out.add(RepeatBlock(
        count: count, items: [work, if (recovery != null) recovery]));
    return true;
  }

  /// "8 km locker. Die letzten 2 km zügig." -> 6 km easy + 2 km fast.
  bool _lastKm(RegExpMatch m) {
    final meters =
        (double.parse(m.group(1)!.replaceAll(',', '.')) * 1000).round();
    final kind = _kindOf(m.group(2)!);
    final prev = out.isEmpty ? null : out.last;
    if (kind == null ||
        prev is! WorkoutStep ||
        prev.endKind != EndKind.distance ||
        prev.value <= meters ||
        kind.type == prev.type) {
      return true; // just advice, nothing to change
    }
    prev.value -= meters;
    out.add(WorkoutStep.distance(kind.type, meters,
        pace: _paceIn(m.group(2)!), name: kind.name));
    return true;
  }
}

/// The part after "dazwischen": "200 m traben", "1:30 min Gehpause",
/// "locker zurückgehen". Null if it has numbers we can't read.
WorkoutStep? _recoveryStep(String text) {
  final t = text.replaceAll(_textPace, ' ');
  final kind = _kindOf(t);
  final am = _amountRe.firstMatch(t);
  if (am == null) {
    if (RegExp(r'\d').hasMatch(t)) return null;
    // "dazwischen locker zurückgehen": until you tap Next.
    return WorkoutStep.manual(StepType.rest, name: kind?.name ?? 'Walk back');
  }
  final amount = _amountOf(am);
  if (amount == null) return null;
  final type = kind?.type == StepType.rest ? StepType.rest : StepType.jog;
  return _stepOf(amount, type);
}

/// 🏁 events: the race distance from the title ("(6,8 km)") and the goal
/// pace from the description ("Ziel: ~38:30 (5:40 min/km)"). Without a
/// distance, the race ends when you tap Next.
WorkoutStep _raceStep(String title, List<String> lines) {
  final km =
      RegExp(r'(\d+(?:[.,]\d+)?)\s*km', caseSensitive: false).firstMatch(title);
  if (km == null) return WorkoutStep.manual(StepType.fast, name: 'Race');
  final meters =
      (double.parse(km.group(1)!.replaceAll(',', '.')) * 1000).round();
  final goalLine = lines.firstWhere(
      (l) => RegExp(r'^\s*(ziel|goal)\b', caseSensitive: false).hasMatch(l),
      orElse: () => '');
  return WorkoutStep.distance(StepType.fast, meters,
      pace: _paceIn(goalLine), name: 'Race');
}

String _capitalize(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
