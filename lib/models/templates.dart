import 'workout.dart';

/// Pace helper: m:ss -> seconds per km.
int _p(int min, int sec) => min * 60 + sec;

/// Easy pace from the training plan: 6:30–7:00 /km.
final _easyPace = PaceRange(_p(6, 30), _p(7, 0));

List<WorkoutItem> _strides(int count) => [
      RepeatBlock(count: count, items: [
        WorkoutStep.distance(StepType.fast, 80, name: 'Stride'),
        WorkoutStep.manual(StepType.rest, name: 'Walk back'),
      ]),
    ];

WorkoutStep _warmUp(int minutes) =>
    WorkoutStep.time(StepType.warmUp, minutes * 60, pace: _easyPace);

WorkoutStep _coolDown(int minutes) =>
    WorkoutStep.time(StepType.coolDown, minutes * 60, pace: _easyPace);

/// A built-in template. [build] returns a fresh workout each time.
class WorkoutTemplate {
  const WorkoutTemplate(this.title, this.subtitle, this.build);
  final String title;
  final String subtitle;
  final Workout Function() build;
}

/// The 8 templates taken from the "Training" calendar plan (see SPEC.md 2.4).
final List<WorkoutTemplate> builtInTemplates = [
  WorkoutTemplate(
    'Easy run + strides',
    'Easy 5 km, then 4 × 80 m strides',
    () => Workout(name: 'Easy run + strides', items: [
      WorkoutStep.distance(StepType.easy, 5000, pace: _easyPace),
      ..._strides(4),
    ]),
  ),
  WorkoutTemplate(
    'Easy run',
    'Easy 7 km at 6:30–7:00',
    () => Workout(name: 'Easy run', items: [
      WorkoutStep.distance(StepType.easy, 7000, pace: _easyPace),
    ]),
  ),
  WorkoutTemplate(
    '6 × 400 m',
    '400 m @ ~5:00 with 200 m jog',
    () => Workout(name: '6 × 400 m', items: [
      _warmUp(15),
      RepeatBlock(count: 6, items: [
        WorkoutStep.distance(StepType.fast, 400,
            pace: PaceRange.around(_p(5, 0))),
        WorkoutStep.distance(StepType.jog, 200),
      ]),
      _coolDown(10),
    ]),
  ),
  WorkoutTemplate(
    '4 × 1 km',
    '1 km @ ~5:20 with 2 min jog',
    () => Workout(name: '4 × 1 km', items: [
      _warmUp(15),
      RepeatBlock(count: 4, items: [
        WorkoutStep.distance(StepType.fast, 1000,
            pace: PaceRange.around(_p(5, 20))),
        WorkoutStep.time(StepType.jog, 120),
      ]),
      _coolDown(10),
    ]),
  ),
  WorkoutTemplate(
    '5 × 1 km',
    '1 km @ ~5:15 with 2 min jog',
    () => Workout(name: '5 × 1 km', items: [
      _warmUp(15),
      RepeatBlock(count: 5, items: [
        WorkoutStep.distance(StepType.fast, 1000,
            pace: PaceRange.around(_p(5, 15))),
        WorkoutStep.time(StepType.jog, 120),
      ]),
      _coolDown(10),
    ]),
  ),
  WorkoutTemplate(
    '3 km race-pace tempo',
    '3 km in one go @ ~5:40',
    () => Workout(name: '3 km race-pace tempo', items: [
      _warmUp(15),
      WorkoutStep.distance(StepType.fast, 3000,
          pace: PaceRange.around(_p(5, 40)), name: 'Tempo'),
      _coolDown(10),
    ]),
  ),
  WorkoutTemplate(
    '3 × 1.5 km race pace',
    '1.5 km @ ~5:40 with 2 min jog',
    () => Workout(name: '3 × 1.5 km race pace', items: [
      _warmUp(15),
      RepeatBlock(count: 3, items: [
        WorkoutStep.distance(StepType.fast, 1500,
            pace: PaceRange.around(_p(5, 40))),
        WorkoutStep.time(StepType.jog, 120),
      ]),
      _coolDown(10),
    ]),
  ),
  WorkoutTemplate(
    'Race: Silvesterlauf 6.8 km',
    'Warm-up, strides, 6.8 km @ 5:40 (goal 38:30)',
    () => Workout(name: 'Silvesterlauf 6.8 km', items: [
      WorkoutStep.time(StepType.warmUp, 12 * 60, pace: _easyPace),
      ..._strides(4),
      WorkoutStep.manual(StepType.rest, name: 'Ready at the start'),
      WorkoutStep.distance(StepType.fast, 6800,
          pace: PaceRange.around(_p(5, 40)), name: 'Race'),
    ]),
  ),
];
