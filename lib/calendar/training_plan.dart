import 'package:device_calendar/device_calendar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/settings.dart';
import 'plan_parser.dart';

class CalendarInfo {
  const CalendarInfo(this.id, this.name, [this.account]);
  final String id;
  final String name;
  final String? account;
}

/// A run from the training calendar.
class PlannedRun {
  PlannedRun({
    required this.title,
    required this.start,
    this.description,
    this.allDay = false,
  }) : parsed = parsePlannedRun(title: title, description: description);

  final String title;
  final String? description;
  final DateTime start;
  final bool allDay;

  /// The workout read from the event, or null if it could not be read.
  final ParseResult? parsed;

  String get name => cleanTitle(title);
}

/// Reads the iPhone's calendars (Apple EventKit). Google calendars synced to
/// the iPhone show up here too, without any Google login in the app.
abstract class CalendarSource {
  /// Asks for calendar access (once). True if granted.
  Future<bool> requestAccess();
  Future<bool> hasAccess();
  Future<List<CalendarInfo>> calendars();
  Future<List<PlannedRun>> events(
      String calendarId, DateTime from, DateTime to);
}

class DeviceCalendarSource implements CalendarSource {
  final _plugin = DeviceCalendarPlugin();

  /// Our own iOS code (AppDelegate.swift): asks for *full* access on iOS 17+,
  /// which the plugin's request doesn't do.
  static const _native = MethodChannel('interval_runner/calendar');

  @override
  Future<bool> requestAccess() async {
    if (await hasAccess()) return true;
    try {
      return await _native.invokeMethod<bool>('requestFullAccess') ?? false;
    } on MissingPluginException {
      return (await _plugin.requestPermissions()).data == true;
    }
  }

  static T _check<T extends Object>(Result<T> res, String what) {
    if (!res.isSuccess) {
      final why = res.errors.map((e) => e.errorMessage).join(', ');
      throw Exception('$what failed${why.isEmpty ? '' : ': $why'}');
    }
    return res.data!;
  }

  @override
  Future<bool> hasAccess() async =>
      (await _plugin.hasPermissions()).data == true;

  @override
  Future<List<CalendarInfo>> calendars() async {
    final list = _check(await _plugin.retrieveCalendars(), 'Reading calendars');
    return [
      for (final c in list)
        if (c.id != null) CalendarInfo(c.id!, c.name ?? '?', c.accountName),
    ];
  }

  @override
  Future<List<PlannedRun>> events(
      String calendarId, DateTime from, DateTime to) async {
    final list = _check(
        await _plugin.retrieveEvents(
            calendarId, RetrieveEventsParams(startDate: from, endDate: to)),
        'Reading events');
    return [
      for (final e in list)
        if (e.title != null && e.start != null)
          PlannedRun(
            title: e.title!,
            description: e.description,
            // Plain local time (independent of the plugin's time zone setup).
            start: DateTime.fromMillisecondsSinceEpoch(
                e.start!.millisecondsSinceEpoch),
            allDay: e.allDay ?? false,
          ),
    ];
  }
}

/// Sample calendar for the browser version (testing on Windows).
class DemoCalendarSource implements CalendarSource {
  @override
  Future<bool> requestAccess() async => true;
  @override
  Future<bool> hasAccess() async => true;
  @override
  Future<List<CalendarInfo>> calendars() async =>
      const [CalendarInfo('demo', 'Training', 'Demo')];

  @override
  Future<List<PlannedRun>> events(
      String calendarId, DateTime from, DateTime to) async {
    final today = DateTime.now();
    DateTime day(int d, int h) =>
        DateTime(today.year, today.month, today.day + d, h);
    return [
      PlannedRun(
          title: '🏃 Intervalle: 6×400 m',
          start: day(0, 18),
          description: '- 15 min einlaufen locker\n'
              '- 6× 400 m schnell (~5:00 min/km), dazwischen 200 m traben\n'
              '- 10 min auslaufen'),
      PlannedRun(title: '💪 Kraft: Heimworkout 45 min', start: day(1, 18)),
      PlannedRun(
          title: '🏃 Langer Lauf: 8 km locker',
          start: day(3, 9),
          description: '8 km locker (6:30–7:00 min/km).'),
    ];
  }
}

enum PlanState {
  notSetUp,
  noAccess,

  /// The chosen calendar is gone (e.g. the Google account was re-added).
  calendarMissing,
  loading,
  ready,
  error,
}

/// Today's (and the next) planned run from the chosen training calendar.
class TrainingPlan extends ChangeNotifier {
  TrainingPlan(
      {required this.source, required this.settings, DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final CalendarSource source;
  final AppSettings settings;
  final DateTime Function() _now;

  PlanState state = PlanState.notSetUp;
  String? error;

  /// Runs from today on (next 7 days), in order.
  List<PlannedRun> upcoming = const [];

  /// Runs planned for today.
  List<PlannedRun> get today {
    final n = _now();
    return upcoming
        .where((r) =>
            r.start.year == n.year &&
            r.start.month == n.month &&
            r.start.day == n.day)
        .toList();
  }

  /// The first planned run after today.
  PlannedRun? get next {
    final n = _now();
    final endOfToday = DateTime(n.year, n.month, n.day + 1);
    for (final r in upcoming) {
      if (!r.start.isBefore(endOfToday)) return r;
    }
    return null;
  }

  String? get calendarName => settings.trainingCalendarName;

  Future<void> refresh() async {
    final id = settings.trainingCalendarId;
    if (id == null) {
      _set(PlanState.notSetUp);
      return;
    }
    if (state != PlanState.ready) _set(PlanState.loading);
    try {
      if (!await source.hasAccess()) {
        _set(PlanState.noAccess);
        return;
      }
      final cal = await _findCalendar(id);
      if (cal == null) {
        upcoming = const [];
        _set(PlanState.calendarMissing);
        return;
      }
      final n = _now();
      final from = DateTime(n.year, n.month, n.day);
      final events =
          await source.events(cal, from, from.add(const Duration(days: 8)));
      upcoming = events.where((e) => isRunEvent(e.title)).toList()
        ..sort((a, b) => a.start.compareTo(b.start));
      error = null;
      _set(PlanState.ready);
    } catch (e) {
      error = 'Could not read the calendar: $e';
      _set(PlanState.error);
    }
  }

  /// The saved calendar's id. iOS may give a calendar a new id (account
  /// removed and added again): then it is found again by its name.
  Future<String?> _findCalendar(String id) async {
    final all = await source.calendars();
    if (all.any((c) => c.id == id)) return id;
    final name = settings.trainingCalendarName;
    final same = all.where((c) => c.name == name).toList();
    if (same.length != 1) return null;
    settings.trainingCalendarId = same.single.id;
    return same.single.id;
  }

  /// "Try again" after access was denied: asks again (iOS shows the prompt
  /// only once; after that the user has to allow it in Settings).
  Future<void> requestAccessAndRefresh() async {
    await source.requestAccess();
    await refresh();
  }

  /// Asks for access and lists the calendars (for Settings).
  Future<List<CalendarInfo>?> availableCalendars() async {
    if (!await source.requestAccess()) {
      _set(PlanState.noAccess);
      return null;
    }
    return source.calendars();
  }

  Future<void> choose(CalendarInfo c) async {
    settings.trainingCalendarId = c.id;
    settings.trainingCalendarName = c.name;
    await refresh();
  }

  Future<void> forget() async {
    settings.trainingCalendarId = null;
    settings.trainingCalendarName = null;
    upcoming = const [];
    await refresh();
  }

  void _set(PlanState s) {
    state = s;
    notifyListeners();
  }
}

/// The calendar named like the plan ("Training"), if there is one.
CalendarInfo? suggestTrainingCalendar(List<CalendarInfo> all) {
  for (final c in all) {
    if (c.name.toLowerCase().contains('training')) return c;
  }
  return null;
}

/// Not on the web: the browser version uses [DemoCalendarSource].
CalendarSource defaultCalendarSource() =>
    kIsWeb ? DemoCalendarSource() : DeviceCalendarSource();
