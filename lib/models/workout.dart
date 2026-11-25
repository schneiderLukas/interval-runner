import 'dart:math';

/// What kind of running a step is. Decides color, icon and voice label.
enum StepType {
  warmUp('Warm-up'),
  easy('Easy'),
  fast('Fast'),
  jog('Jog'),
  rest('Rest'),
  coolDown('Cool-down');

  const StepType(this.label);
  final String label;
}

/// How a step ends.
enum EndKind {
  distance, // value = meters
  time, // value = seconds
  manual, // user taps "next"
}

/// Target pace range in seconds per km. [fastest] <= [slowest].
class PaceRange {
  const PaceRange(this.fastest, this.slowest)
      : assert(fastest > 0 && fastest <= slowest);

  /// A range of ± [tolerance] seconds around [center].
  factory PaceRange.around(int center, {int tolerance = 5}) =>
      PaceRange(center - tolerance, center + tolerance);

  final int fastest;
  final int slowest;

  double get middle => (fastest + slowest) / 2;

  Map<String, dynamic> toJson() => {'fastest': fastest, 'slowest': slowest};
  factory PaceRange.fromJson(Map<String, dynamic> j) =>
      PaceRange(j['fastest'] as int, j['slowest'] as int);

  @override
  bool operator ==(Object other) =>
      other is PaceRange && other.fastest == fastest && other.slowest == slowest;

  @override
  int get hashCode => Object.hash(fastest, slowest);
}

final _random = Random();
int _idCounter = 0;

/// Unique enough id for local use (no server involved).
String newId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
    '${(_idCounter++).toRadixString(36)}'
    '${_random.nextInt(1 << 20).toRadixString(36)}';

/// An entry in a workout: either a [WorkoutStep] or a [RepeatBlock].
sealed class WorkoutItem {
  WorkoutItem(String? id) : id = id ?? newId();
  final String id;

  Map<String, dynamic> toJson();

  /// Deep copy with fresh ids (used for duplicate / templates).
  WorkoutItem copyFresh();

  static WorkoutItem fromJson(Map<String, dynamic> j) => switch (j['kind']) {
        'step' => WorkoutStep.fromJson(j),
        'repeat' => RepeatBlock.fromJson(j),
        _ => throw FormatException('Unknown item kind: ${j['kind']}'),
      };
}

class WorkoutStep extends WorkoutItem {
  WorkoutStep({
    String? id,
    required this.type,
    required this.endKind,
    this.value = 0,
    this.pace,
    this.name,
  }) : super(id);

  WorkoutStep.distance(this.type, int meters, {this.pace, this.name})
      : endKind = EndKind.distance,
        value = meters,
        super(null);

  WorkoutStep.time(this.type, int seconds, {this.pace, this.name})
      : endKind = EndKind.time,
        value = seconds,
        super(null);

  WorkoutStep.manual(this.type, {this.name})
      : endKind = EndKind.manual,
        value = 0,
        pace = null,
        super(null);

  StepType type;
  EndKind endKind;

  /// Meters for [EndKind.distance], seconds for [EndKind.time], unused for manual.
  int value;
  PaceRange? pace;

  /// Optional custom name, e.g. "Strides" or "Race".
  String? name;

  String get displayName =>
      (name != null && name!.trim().isNotEmpty) ? name!.trim() : type.label;

  @override
  Map<String, dynamic> toJson() => {
        'kind': 'step',
        'id': id,
        'type': type.name,
        'endKind': endKind.name,
        'value': value,
        if (pace != null) 'pace': pace!.toJson(),
        if (name != null) 'name': name,
      };

  factory WorkoutStep.fromJson(Map<String, dynamic> j) => WorkoutStep(
        id: j['id'] as String?,
        type: StepType.values.byName(j['type'] as String),
        endKind: EndKind.values.byName(j['endKind'] as String),
        value: j['value'] as int? ?? 0,
        pace: j['pace'] == null
            ? null
            : PaceRange.fromJson(j['pace'] as Map<String, dynamic>),
        name: j['name'] as String?,
      );

  @override
  WorkoutStep copyFresh() => WorkoutStep(
      type: type, endKind: endKind, value: value, pace: pace, name: name);
}

class RepeatBlock extends WorkoutItem {
  RepeatBlock({String? id, required this.count, required this.items})
      : assert(count >= 1),
        super(id);

  int count;
  List<WorkoutItem> items;

  @override
  Map<String, dynamic> toJson() => {
        'kind': 'repeat',
        'id': id,
        'count': count,
        'items': items.map((e) => e.toJson()).toList(),
      };

  factory RepeatBlock.fromJson(Map<String, dynamic> j) => RepeatBlock(
        id: j['id'] as String?,
        count: j['count'] as int,
        items: (j['items'] as List)
            .map((e) => WorkoutItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  @override
  RepeatBlock copyFresh() => RepeatBlock(
      count: count, items: items.map((e) => e.copyFresh()).toList());
}

/// One step as it will actually be run, after expanding repeats.
class FlatStep {
  const FlatStep(this.step, this.repeatPath);

  final WorkoutStep step;

  /// For each enclosing repeat block, outermost first: (current rep, total).
  /// Empty for steps outside any repeat.
  final List<(int, int)> repeatPath;

  /// e.g. "Rep 3/6" or "Set 2/3 · Rep 4/4"; empty outside repeats.
  String get repeatLabel {
    if (repeatPath.isEmpty) return '';
    if (repeatPath.length == 1) {
      return 'Rep ${repeatPath[0].$1}/${repeatPath[0].$2}';
    }
    final outer = repeatPath[repeatPath.length - 2];
    final inner = repeatPath.last;
    return 'Set ${outer.$1}/${outer.$2} · Rep ${inner.$1}/${inner.$2}';
  }
}

/// Assumed paces (s/km) when a step has no target, used only for estimates.
const defaultPaceFor = {
  StepType.warmUp: 405, // 6:45
  StepType.easy: 405,
  StepType.fast: 300, // 5:00
  StepType.jog: 420, // 7:00
  StepType.rest: 720, // walking, 12:00
  StepType.coolDown: 405,
};

/// Assumed duration of a manual step, e.g. walking back after a stride.
const manualStepEstimateSeconds = 60;

class WorkoutEstimate {
  const WorkoutEstimate(this.meters, this.seconds);
  final double meters;
  final double seconds;
}

class Workout {
  Workout({String? id, required this.name, List<WorkoutItem>? items})
      : id = id ?? newId(),
        items = items ?? [];

  final String id;
  String name;
  List<WorkoutItem> items;

  /// Expands repeat blocks into the linear list of steps that will be run.
  List<FlatStep> flatten() {
    final out = <FlatStep>[];
    void walk(List<WorkoutItem> items, List<(int, int)> path) {
      for (final item in items) {
        switch (item) {
          case WorkoutStep():
            out.add(FlatStep(item, List.unmodifiable(path)));
          case RepeatBlock():
            for (var rep = 1; rep <= item.count; rep++) {
              walk(item.items, [...path, (rep, item.count)]);
            }
        }
      }
    }

    walk(items, const []);
    return out;
  }

  /// Estimated total distance and duration.
  WorkoutEstimate estimate() {
    var meters = 0.0;
    var seconds = 0.0;
    for (final f in flatten()) {
      final s = f.step;
      final pace = s.pace?.middle ?? defaultPaceFor[s.type]!.toDouble();
      switch (s.endKind) {
        case EndKind.distance:
          meters += s.value;
          seconds += s.value / 1000 * pace;
        case EndKind.time:
          seconds += s.value;
          meters += s.value / pace * 1000;
        case EndKind.manual:
          seconds += manualStepEstimateSeconds;
          meters += manualStepEstimateSeconds / pace * 1000;
      }
    }
    return WorkoutEstimate(meters, seconds);
  }

  /// True if any step needs GPS distance (not allowed in treadmill mode).
  bool get needsGps =>
      flatten().any((f) => f.step.endKind == EndKind.distance);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'items': items.map((e) => e.toJson()).toList(),
      };

  factory Workout.fromJson(Map<String, dynamic> j) => Workout(
        id: j['id'] as String?,
        name: j['name'] as String,
        items: (j['items'] as List)
            .map((e) => WorkoutItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  /// Deep copy with fresh ids.
  Workout copyFresh({String? name}) => Workout(
      name: name ?? this.name,
      items: items.map((e) => e.copyFresh()).toList());
}
