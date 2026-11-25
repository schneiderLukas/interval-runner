import 'package:flutter/material.dart';

import '../models/workout.dart';

/// Colors per step type (SPEC 6): warm-up/cool-down grey, fast orange,
/// easy/jog green, rest blue.
Color stepColor(StepType t) => switch (t) {
      StepType.warmUp || StepType.coolDown => const Color(0xFF8E8E93),
      StepType.fast => const Color(0xFFFF6B1A),
      StepType.easy || StepType.jog => const Color(0xFF34C759),
      StepType.rest => const Color(0xFF0A84FF),
    };

IconData stepIcon(StepType t) => switch (t) {
      StepType.warmUp => Icons.wb_twilight,
      StepType.easy => Icons.directions_run,
      StepType.fast => Icons.bolt,
      StepType.jog => Icons.directions_walk,
      StepType.rest => Icons.pause_circle_outline,
      StepType.coolDown => Icons.ac_unit,
    };
