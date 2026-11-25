import 'package:flutter/widgets.dart';

import 'calendar/training_plan.dart';
import 'strava/strava_client.dart';
import 'strava/upload_queue.dart';

/// Makes the Strava client and the upload queue available to all screens.
class Services extends InheritedWidget {
  const Services({
    super.key,
    required this.strava,
    required this.uploads,
    this.plan,
    required super.child,
  });

  final StravaClient strava;
  final UploadQueue uploads;

  /// Null in tests that don't need the training calendar.
  final TrainingPlan? plan;

  /// Null in tests that build single screens without the app around them.
  static Services? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Services>();

  @override
  bool updateShouldNotify(Services oldWidget) =>
      strava != oldWidget.strava ||
      uploads != oldWidget.uploads ||
      plan != oldWidget.plan;
}
