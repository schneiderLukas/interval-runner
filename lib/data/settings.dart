import 'package:shared_preferences/shared_preferences.dart';

/// Small user preferences kept on the phone.
class AppSettings {
  AppSettings(this._prefs);

  final SharedPreferences _prefs;

  static Future<AppSettings> open() async =>
      AppSettings(await SharedPreferences.getInstance());

  static const _autoPause = 'settings.autoPause';
  static const _treadmill = 'settings.treadmill';
  static const _beepVolume = 'settings.beepVolume';
  static const _stravaAuto = 'settings.stravaAutoUpload';
  static const _calId = 'settings.trainingCalendarId';
  static const _calName = 'settings.trainingCalendarName';
  static const _heartRate = 'settings.heartRate';

  /// Heart rate from AirPods Pro 3 / Apple Watch (SPEC 3.3). On by default.
  bool get heartRate => _prefs.getBool(_heartRate) ?? true;
  set heartRate(bool v) => _prefs.setBool(_heartRate, v);

  /// Off by default (SPEC 3.1): in intervals a stop is often part of the rest.
  bool get autoPause => _prefs.getBool(_autoPause) ?? false;
  set autoPause(bool v) => _prefs.setBool(_autoPause, v);

  bool get treadmill => _prefs.getBool(_treadmill) ?? false;
  set treadmill(bool v) => _prefs.setBool(_treadmill, v);

  /// Beep loudness 0..1 (speech is not affected). Default: low.
  double get beepVolume => _prefs.getDouble(_beepVolume) ?? BeepVolume.low;
  set beepVolume(double v) => _prefs.setDouble(_beepVolume, v);

  /// Automatic Strava upload needs a paid Strava subscription (API rules
  /// since June 2026). Off: runs are exported as files and uploaded by hand
  /// on strava.com/upload (free).
  bool get stravaAutoUpload => _prefs.getBool(_stravaAuto) ?? false;
  set stravaAutoUpload(bool v) => _prefs.setBool(_stravaAuto, v);

  /// The iPhone calendar the training plan is read from (SPEC 2.5).
  String? get trainingCalendarId => _prefs.getString(_calId);
  set trainingCalendarId(String? v) =>
      v == null ? _prefs.remove(_calId) : _prefs.setString(_calId, v);
  String? get trainingCalendarName => _prefs.getString(_calName);
  set trainingCalendarName(String? v) =>
      v == null ? _prefs.remove(_calName) : _prefs.setString(_calName, v);
}

/// The three beep volume levels offered in the start options.
abstract final class BeepVolume {
  static const low = 0.25;
  static const medium = 0.5;
  static const high = 1.0;
}
