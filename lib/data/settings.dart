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
}

/// The three beep volume levels offered in the start options.
abstract final class BeepVolume {
  static const low = 0.25;
  static const medium = 0.5;
  static const high = 1.0;
}
