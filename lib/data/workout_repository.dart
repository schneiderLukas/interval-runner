import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/workout.dart';

/// Keeps the user's workouts on the phone (as JSON in SharedPreferences).
class WorkoutRepository extends ChangeNotifier {
  WorkoutRepository(this._prefs) {
    _load();
  }

  static const _key = 'workouts.v1';

  final SharedPreferences _prefs;
  final List<Workout> _workouts = [];

  List<Workout> get workouts => List.unmodifiable(_workouts);

  static Future<WorkoutRepository> open() async =>
      WorkoutRepository(await SharedPreferences.getInstance());

  void _load() {
    final raw = _prefs.getString(_key);
    if (raw == null) return;
    try {
      final list = jsonDecode(raw) as List;
      _workouts.addAll(
          list.map((e) => Workout.fromJson(e as Map<String, dynamic>)));
    } catch (e) {
      // Corrupt data should never crash the app; start empty but keep a copy.
      debugPrint('Could not read saved workouts: $e');
      _prefs.setString('$_key.corrupt', raw);
    }
  }

  Future<void> _save() async {
    await _prefs.setString(
        _key, jsonEncode(_workouts.map((w) => w.toJson()).toList()));
  }

  Workout? byId(String id) {
    for (final w in _workouts) {
      if (w.id == id) return w;
    }
    return null;
  }

  /// Adds a new workout or replaces the one with the same id.
  Future<void> upsert(Workout workout) async {
    final i = _workouts.indexWhere((w) => w.id == workout.id);
    if (i >= 0) {
      _workouts[i] = workout;
    } else {
      _workouts.add(workout);
    }
    notifyListeners();
    await _save();
  }

  Future<void> delete(String id) async {
    _workouts.removeWhere((w) => w.id == id);
    notifyListeners();
    await _save();
  }

  Future<Workout> duplicate(Workout w) async {
    final copy = w.copyFresh(name: '${w.name} (copy)');
    final i = _workouts.indexWhere((x) => x.id == w.id);
    _workouts.insert(i < 0 ? _workouts.length : i + 1, copy);
    notifyListeners();
    await _save();
    return copy;
  }
}
