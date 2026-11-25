import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A tiny simulated Strava API for tests.
class FakeStrava {
  bool online = true;

  /// Simulates a Wi-Fi login page: every request gets an HTML page.
  bool captivePortal = false;
  final deauthorizedWith = <String?>[];
  int now = 1800000000; // seconds since epoch (for token expiry)

  String accessToken = 'access-1';
  String refreshToken = 'refresh-1';
  int refreshCount = 0;

  /// When set, the next upload is answered with this processing error.
  String? nextUploadError;

  /// How many status polls an upload needs before it gets an activity id.
  int processingPolls = 1;

  final uploads = <int, Map<String, dynamic>>{};
  final uploadBodies = <String>[];
  final requests = <String>[];
  int _nextId = 100;
  final _seenExternalIds = <String, int>{};

  late final http.Client client = MockClient(_handle);

  Future<http.Response> _handle(http.Request req) async {
    requests.add('${req.method} ${req.url.path}');
    if (!online) throw http.ClientException('offline');
    if (captivePortal) {
      return http.Response(
          '<html><body>Please log in to Wi-Fi</body></html>', 200,
          headers: {'content-type': 'text/html'});
    }

    if (req.url.path == '/oauth/token') {
      final body = req.bodyFields;
      if (body['client_secret'] != 'secret-secret-secret-secret') {
        return http.Response('{"message":"Bad Request"}', 400);
      }
      if (body['grant_type'] == 'refresh_token') {
        if (body['refresh_token'] != refreshToken) {
          return http.Response('{"message":"Bad Request"}', 400);
        }
        refreshCount++;
        accessToken = 'access-${refreshCount + 1}';
      }
      return _json({
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_at': now + 6 * 3600,
        'athlete': {'firstname': 'Lukas', 'lastname': 'Runner'},
      });
    }

    if (req.headers['Authorization'] != 'Bearer $accessToken') {
      return http.Response('{"message":"Authorization Error"}', 401);
    }

    if (req.method == 'POST' && req.url.path == '/api/v3/uploads') {
      final body = utf8.decode(req.bodyBytes, allowMalformed: true);
      uploadBodies.add(body);
      final ext = RegExp(r'name="external_id"\r\n\r\n([^\r]+)')
          .firstMatch(body)
          ?.group(1);
      final id = _nextId++;
      String? error = nextUploadError;
      nextUploadError = null;
      if (ext != null && _seenExternalIds.containsKey(ext)) {
        error = '$ext.tcx duplicate of <a href=\'/activities/'
            '${_seenExternalIds[ext]}\' target=\'_blank\'>Run</a>';
      }
      uploads[id] = {
        'id': id,
        'external_id': ext,
        'error': error,
        'status': error == null
            ? 'Your activity is still being processed.'
            : 'There was an error processing your activity.',
        'activity_id': null,
        'polls': 0,
      };
      return _json(_public(uploads[id]!), 201);
    }

    final m = RegExp(r'^/api/v3/uploads/(\d+)$').firstMatch(req.url.path);
    if (req.method == 'GET' && m != null) {
      final u = uploads[int.parse(m.group(1)!)];
      if (u == null) return http.Response('{"message":"Not Found"}', 404);
      if (u['error'] == null) {
        u['polls'] = (u['polls'] as int) + 1;
        if (u['polls'] as int >= processingPolls) {
          final activityId = 9000 + (u['id'] as int);
          u['activity_id'] = activityId;
          u['status'] = 'Your activity is ready.';
          if (u['external_id'] != null) {
            _seenExternalIds[u['external_id'] as String] = activityId;
          }
        }
      }
      return _json(_public(u));
    }

    if (req.url.path == '/oauth/deauthorize') {
      deauthorizedWith.add(req.headers['Authorization']);
      return _json({});
    }
    return http.Response('not found', 404);
  }

  Map<String, dynamic> _public(Map<String, dynamic> u) =>
      Map.of(u)..remove('polls');

  http.Response _json(Object body, [int status = 200]) =>
      http.Response(jsonEncode(body), status,
          headers: {'content-type': 'application/json'});
}
