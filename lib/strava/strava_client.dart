import 'dart:async';
import 'dart:convert';
import 'dart:io' show gzip;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:http/http.dart' as http;

/// The user's own Strava API app plus the login tokens.
///
/// Client ID / secret are entered in Settings (never stored in the code or
/// on GitHub). Everything is kept in the iPhone keychain.
class StravaCredentials {
  StravaCredentials({
    required this.clientId,
    required this.clientSecret,
    this.accessToken,
    this.refreshToken,
    this.expiresAt,
    this.athleteName,
  });

  final String clientId;
  final String clientSecret;
  String? accessToken;
  String? refreshToken;

  /// Seconds since epoch when [accessToken] expires.
  int? expiresAt;
  String? athleteName;

  bool get isConnected => refreshToken != null;

  Map<String, dynamic> toJson() => {
        'clientId': clientId,
        'clientSecret': clientSecret,
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'expiresAt': expiresAt,
        'athleteName': athleteName,
      };

  factory StravaCredentials.fromJson(Map<String, dynamic> j) =>
      StravaCredentials(
        clientId: j['clientId'] as String,
        clientSecret: j['clientSecret'] as String,
        accessToken: j['accessToken'] as String?,
        refreshToken: j['refreshToken'] as String?,
        expiresAt: j['expiresAt'] as int?,
        athleteName: j['athleteName'] as String?,
      );
}

abstract class CredentialStore {
  Future<StravaCredentials?> load();
  Future<void> save(StravaCredentials c);
  Future<void> clear();
}

class SecureCredentialStore implements CredentialStore {
  static const _key = 'strava.credentials.v1';
  final _storage = const FlutterSecureStorage();

  @override
  Future<StravaCredentials?> load() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return null;
    try {
      return StravaCredentials.fromJson(
          jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(StravaCredentials c) =>
      _storage.write(key: _key, value: jsonEncode(c.toJson()));

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class MemoryCredentialStore implements CredentialStore {
  MemoryCredentialStore([this._c]);
  StravaCredentials? _c;
  @override
  Future<StravaCredentials?> load() async => _c;
  @override
  Future<void> save(StravaCredentials c) async => _c = c;
  @override
  Future<void> clear() async => _c = null;
}

class StravaException implements Exception {
  const StravaException(this.message,
      {this.retryable = false, this.authFailed = false});
  final String message;

  /// Temporary problem (offline, rate limit, server error): try again later.
  final bool retryable;

  /// Login is no longer valid: the user must connect again.
  final bool authFailed;

  @override
  String toString() => message;
}

/// Result of an upload, as reported by Strava.
class UploadStatus {
  const UploadStatus({
    required this.id,
    this.status,
    this.error,
    this.activityId,
  });

  factory UploadStatus.fromJson(Map<String, dynamic> j) => UploadStatus(
        id: (j['id'] as num).toInt(),
        status: j['status'] as String?,
        error: j['error'] as String?,
        activityId: (j['activity_id'] as num?)?.toInt(),
      );

  final int id;
  final String? status;
  final String? error;
  final int? activityId;

  bool get isDone => activityId != null;
  bool get isError => error != null && error!.isNotEmpty;

  /// Strava answers "… duplicate of <a href='/activities/123'>…" when the
  /// same run was uploaded before. That counts as success.
  int? get duplicateOf {
    final e = error;
    if (e == null || !e.toLowerCase().contains('duplicate')) return null;
    final m = RegExp(r'activities/(\d+)').firstMatch(e);
    return m == null ? null : int.parse(m.group(1)!);
  }
}

typedef Authenticator = Future<String> Function(String url);

/// Opens Strava's login page and returns the redirect URL with the code.
Future<String> webAuthenticate(String url) => FlutterWebAuth2.authenticate(
      url: url,
      callbackUrlScheme: StravaClient.callbackScheme,
      // Share Safari's cookies, so a user already logged in to Strava only
      // has to tap "Authorize".
      options: const FlutterWebAuth2Options(preferEphemeral: false),
    );

/// Talks to the Strava API: login (OAuth), token refresh and uploads.
class StravaClient extends ChangeNotifier {
  StravaClient({
    required CredentialStore store,
    http.Client? httpClient,
    Authenticator? authenticate,
    DateTime Function()? now,
    bool? compress,
  })  : compress = compress ?? !kIsWeb,
        _store = store,
        _http = httpClient ?? http.Client(),
        _authenticate = authenticate ?? webAuthenticate,
        _now = now ?? DateTime.now;

  static const callbackScheme = 'intervalrunner';
  static const redirectUri = '$callbackScheme://localhost';
  static const _timeout = Duration(seconds: 30);

  /// A 1-hour run is ~1 MB of TCX; give slow mobile connections time.
  static const _uploadTimeout = Duration(minutes: 3);

  /// Upload gzip-compressed TCX (about 10x smaller). Not available on web.
  final bool compress;

  /// Changes whenever the login changes (connect, disconnect, new app), so a
  /// token refresh that was in flight cannot bring back an old login.
  int _generation = 0;
  Future<String>? _refreshing;

  final CredentialStore _store;
  final http.Client _http;
  final Authenticator _authenticate;
  final DateTime Function() _now;

  StravaCredentials? _creds;
  StravaCredentials? get credentials => _creds;
  bool get hasApp => _creds != null;
  bool get isConnected => _creds?.isConnected ?? false;
  String? get athleteName => _creds?.athleteName;

  Future<void> load() async {
    _creds = await _store.load();
    notifyListeners();
  }

  /// Saves the user's Strava API app. Changing it logs out.
  Future<void> setApp(String clientId, String clientSecret) async {
    final id = clientId.trim();
    final secret = clientSecret.trim();
    if (!RegExp(r'^\d+$').hasMatch(id)) {
      throw const StravaException('The Client ID is a number, e.g. 123456.');
    }
    if (secret.length < 20) {
      throw const StravaException(
          'The Client Secret looks too short. Copy it from strava.com/settings/api.');
    }
    final old = _creds;
    if (old != null && old.clientId == id && old.clientSecret == secret) return;
    _generation++;
    _creds = StravaCredentials(clientId: id, clientSecret: secret);
    await _store.save(_creds!);
    notifyListeners();
  }

  Uri get authorizeUrl =>
      Uri.https('www.strava.com', '/oauth/mobile/authorize', {
        'client_id': _creds!.clientId,
        'redirect_uri': redirectUri,
        'response_type': 'code',
        'approval_prompt': 'auto',
        'scope': 'activity:write,read',
      });

  /// Opens the Strava login and stores the tokens.
  Future<void> connect() async {
    final c = _creds;
    if (c == null) {
      throw const StravaException(
          'Enter your Strava Client ID and Secret first.');
    }
    final String result;
    try {
      result = await _authenticate(authorizeUrl.toString());
    } catch (e) {
      throw StravaException('Login was cancelled.\n($e)');
    }
    final params = Uri.parse(result).queryParameters;
    if (params['error'] != null) {
      throw StravaException(params['error'] == 'access_denied'
          ? 'You did not allow access on Strava.'
          : 'Strava login failed: ${params['error']}');
    }
    final code = params['code'];
    if (code == null) {
      throw const StravaException('Strava did not send a login code.');
    }
    final scope = params['scope'] ?? '';
    if (!scope.contains('activity:write')) {
      throw const StravaException(
          'Please allow "Upload your activities" on the Strava page, '
          'otherwise runs cannot be uploaded.');
    }

    final json = await _tokenRequest({
      'client_id': c.clientId,
      'client_secret': c.clientSecret,
      'code': code,
      'grant_type': 'authorization_code',
    });
    _generation++;
    _applyTokens(c, json);
    final athlete = json['athlete'];
    if (athlete is Map) {
      c.athleteName = [athlete['firstname'], athlete['lastname']]
          .whereType<String>()
          .join(' ')
          .trim();
    }
    await _store.save(c);
    notifyListeners();
  }

  /// Logs out on this phone and revokes the app's access on Strava.
  Future<void> disconnect() async {
    final c = _creds;
    if (c == null) return;
    // Deauthorizing needs a valid (fresh) token; the stored one is usually
    // expired after a few hours.
    String? token;
    if (c.isConnected) {
      try {
        token = await _validAccessToken();
      } catch (_) {
        token = c.accessToken;
      }
    }
    await _clearTokens(c);
    if (token != null) {
      try {
        await _http.post(Uri.https('www.strava.com', '/oauth/deauthorize'),
            headers: {'Authorization': 'Bearer $token'}).timeout(_timeout);
      } catch (_) {
        // Best effort: the local logout already happened.
      }
    }
  }

  /// Removes the Strava app entirely (ID, secret, tokens).
  Future<void> forgetApp() async {
    await disconnect();
    _generation++;
    _creds = null;
    await _store.clear();
    notifyListeners();
  }

  // Uploads -----------------------------------------------------------------

  Future<UploadStatus> upload({
    required String tcx,
    required String name,
    required String description,
    required String externalId,
    required bool trainer,
  }) async {
    final res = await _authorized((token) {
      final req = http.MultipartRequest(
          'POST', Uri.https('www.strava.com', '/api/v3/uploads'))
        ..headers['Authorization'] = 'Bearer $token'
        ..fields.addAll({
          'data_type': 'tcx',
          'name': name,
          'description': description,
          'external_id': externalId,
          'trainer': trainer ? '1' : '0',
        })
        ..files.add(compress
            ? http.MultipartFile.fromBytes(
                'file', gzip.encode(utf8.encode(tcx)),
                filename: '$externalId.tcx.gz')
            : http.MultipartFile.fromString('file', tcx,
                filename: '$externalId.tcx'));
      if (compress) req.fields['data_type'] = 'tcx.gz';
      return _http.send(req).then(http.Response.fromStream);
    }, timeout: _uploadTimeout);
    return UploadStatus.fromJson(_json(res));
  }

  Future<UploadStatus> uploadStatus(int uploadId) async {
    final res = await _authorized((token) => _http.get(
          Uri.https('www.strava.com', '/api/v3/uploads/$uploadId'),
          headers: {'Authorization': 'Bearer $token'},
        ));
    return UploadStatus.fromJson(_json(res));
  }

  static Uri activityUrl(int activityId) =>
      Uri.https('www.strava.com', '/activities/$activityId');

  // Internals -----------------------------------------------------------------

  /// Runs [call] with a valid access token; refreshes once on 401.
  Future<http.Response> _authorized(
      Future<http.Response> Function(String token) call,
      {Duration timeout = _timeout}) async {
    var token = await _validAccessToken();
    var res = await _guard(() => call(token), timeout: timeout);
    if (res.statusCode == 401) {
      token = await _refresh();
      res = await _guard(() => call(token), timeout: timeout);
      if (res.statusCode == 401) {
        final c = _creds;
        if (c != null) await _clearTokens(c);
        throw const StravaException(
            'Strava login expired. Connect again in Settings.',
            authFailed: true);
      }
    }
    return res;
  }

  Future<String> _validAccessToken() async {
    final c = _creds;
    if (c == null || !c.isConnected) {
      throw const StravaException('Not connected to Strava.', authFailed: true);
    }
    final nowSec = _now().millisecondsSinceEpoch ~/ 1000;
    if (c.accessToken == null || (c.expiresAt ?? 0) - nowSec < 300) {
      return _refresh();
    }
    return c.accessToken!;
  }

  /// Gets a new access token. Only one refresh runs at a time.
  Future<String> _refresh() {
    final running = _refreshing;
    if (running != null) return running;
    final done = Completer<String>();
    _refreshing = done.future;
    _doRefresh()
        .then(done.complete, onError: done.completeError)
        .whenComplete(() => _refreshing = null);
    return done.future;
  }

  Future<String> _doRefresh() async {
    final c = _creds;
    final refresh = c?.refreshToken;
    if (c == null || refresh == null) {
      throw const StravaException('Not connected to Strava.', authFailed: true);
    }
    final gen = _generation;
    final Map<String, dynamic> json;
    try {
      json = await _tokenRequest({
        'client_id': c.clientId,
        'client_secret': c.clientSecret,
        'refresh_token': refresh,
        'grant_type': 'refresh_token',
      }, refreshing: true);
    } on StravaException catch (e) {
      // Access revoked on strava.com, or the secret was reset: log out, so
      // Settings offers "Connect" again.
      if (e.authFailed && gen == _generation) await _clearTokens(c);
      rethrow;
    }
    if (gen != _generation || !identical(c, _creds)) {
      throw const StravaException('The Strava login changed meanwhile.',
          authFailed: true);
    }
    _applyTokens(c, json);
    await _store.save(c);
    return c.accessToken!;
  }

  Future<void> _clearTokens(StravaCredentials c) async {
    _generation++;
    c
      ..accessToken = null
      ..refreshToken = null
      ..expiresAt = null
      ..athleteName = null;
    await _store.save(c);
    notifyListeners();
  }

  void _applyTokens(StravaCredentials c, Map<String, dynamic> json) {
    final access = json['access_token'];
    final refresh = json['refresh_token'];
    if (access is! String || refresh is! String) {
      throw const StravaException('Strava sent an unexpected answer.');
    }
    c
      ..accessToken = access
      ..refreshToken = refresh
      ..expiresAt = (json['expires_at'] as num?)?.toInt();
  }

  Future<Map<String, dynamic>> _tokenRequest(Map<String, String> body,
      {bool refreshing = false}) async {
    final res = await _guard(() =>
        _http.post(Uri.https('www.strava.com', '/oauth/token'), body: body));
    if (res.statusCode == 400 || res.statusCode == 401) {
      // Wrong client secret, or the refresh token was revoked.
      throw StravaException(
          refreshing
              ? 'Strava login expired. Connect again in Settings.'
              : 'Strava rejected the login. Check the Client ID and Secret.',
          authFailed: true);
    }
    return _json(res);
  }

  /// Network errors and server trouble become retryable [StravaException]s.
  Future<http.Response> _guard(Future<http.Response> Function() call,
      {Duration timeout = _timeout}) async {
    final http.Response res;
    try {
      res = await call().timeout(timeout);
    } on StravaException {
      rethrow;
    } catch (_) {
      throw const StravaException('No connection to Strava.', retryable: true);
    }
    if (res.statusCode == 429) {
      throw const StravaException(
          'Strava is busy (rate limit). Will retry later.',
          retryable: true);
    }
    if (res.statusCode >= 500) {
      throw StravaException('Strava server error (${res.statusCode}).',
          retryable: true);
    }
    // Redirects, 403/404: typically a Wi-Fi login page or a proxy, not Strava.
    if ((res.statusCode >= 300 && res.statusCode < 400) ||
        res.statusCode == 403 ||
        res.statusCode == 404) {
      throw StravaException(
          'Could not reach Strava (${res.statusCode}). '
          'Maybe a Wi-Fi login page?',
          retryable: true);
    }
    return res;
  }

  Map<String, dynamic> _json(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StravaException(
          'Strava error ${res.statusCode}: ${_shorten(res.body)}');
    }
    try {
      return jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      // An HTML page instead of JSON: Wi-Fi login page or similar.
      throw const StravaException(
          'Unexpected answer instead of Strava (maybe a Wi-Fi login page).',
          retryable: true);
    }
  }

  static String _shorten(String s) =>
      s.length > 200 ? '${s.substring(0, 200)}…' : s;
}
